/*
    Reconciliação semanal: o estado salvo pelo incremental (int_transactions) bate com um
    recálculo completo a partir da fonte?

    O incremental só lê eventos com _ingested_at acima da marca d'água menos 3h (ADR-0006).
    Uma linha que chegue com _ingested_at mais antigo que isso (backfill que grava o horário
    original, commit do ingestor muito atrasado) fica fora do estado até um full refresh.
    Este teste recalcula o estado de TODAS as transações direto do staging, sem marca d'água,
    e lista as que divergem em qualquer coluna de estado. Implementação independente da do
    modelo (row_number em vez de arg_max) para não repetir um erro dos dois lados.

    Severidade warn: quem reage é scripts/reconciliar.py, que faz o full refresh só da cadeia
    afetada quando este teste devolve linhas (ADR-0016). Faz varredura completa da fonte;
    em produção roda na cadência semanal, fora da execução de 15 min.
*/
{{ config(severity=var('reconciliation_severity', 'warn'), tags=['reconciliation', 'full_scan']) }}

{%- set status_cols = ['authorized', 'captured', 'failed', 'refunded', 'chargeback'] %}

with
    status_events as (
        select *
        from {{ ref('stg_transactions__status_events') }}
        where not is_test
    )

    , settlement_transactions as (
        select *
        from {{ ref('stg_settlement_transactions') }}
    )

    , settlements as (
        select settlement_id
        from {{ ref('stg_settlements') }}
    )

    , saved_state as (
        select *
        from {{ ref('int_transactions') }}
    )

    , ranked_events as (
        select
            transaction_id
            , status
            , row_number() over (
                partition by transaction_id
                order by status_changed_at_utc desc, status_rank desc
            ) as event_rank
        from status_events
    )

    , current_status as (
        select
            transaction_id
            , status as current_status
        from ranked_events
        where event_rank = 1
    )

    , event_summary as (
        select
            transaction_id
            , min(created_at_utc) as created_at_utc
            , max(status_changed_at_utc) as last_status_changed_at_utc
            {%- for s in status_cols %}
            , min(case when status = '{{ s }}' then status_changed_at_utc end) as {{ s }}_at_utc
            {%- endfor %}
            , max(_ingested_at) as _last_ingested_at
        from status_events
        group by transaction_id
    )

    , settlement_links as (
        select
            settlement_transactions.transaction_id
            , settlement_transactions.settlement_id
        from settlement_transactions
        inner join settlements
            on settlement_transactions.settlement_id = settlements.settlement_id
    )

    , expected as (
        select
            event_summary.*
            , current_status.current_status
            , settlement_links.settlement_id
        from event_summary
        inner join current_status
            on event_summary.transaction_id = current_status.transaction_id
        left join settlement_links
            on event_summary.transaction_id = settlement_links.transaction_id
    )

    , compared as (
        select
            coalesce(expected.transaction_id, saved_state.transaction_id) as transaction_id
            , case
                when saved_state.transaction_id is null then 'faltando_no_estado'
                when expected.transaction_id is null then 'sobrando_no_estado'
                when expected._last_ingested_at <> saved_state._last_ingested_at then 'evento_nao_processado'
                when expected.current_status <> saved_state.current_status then 'status_divergente'
                when coalesce(expected.settlement_id, '') <> coalesce(saved_state.settlement_id, '') then 'repasse_divergente'
                when expected.created_at_utc <> saved_state.created_at_utc
                    or expected.last_status_changed_at_utc <> saved_state.last_status_changed_at_utc
                    {%- for s in status_cols %}
                    or coalesce(expected.{{ s }}_at_utc <> saved_state.{{ s }}_at_utc, expected.{{ s }}_at_utc is null <> (saved_state.{{ s }}_at_utc is null))
                    {%- endfor %}
                    then 'momento_divergente'
            end as problema
            , expected.current_status as expected_status
            , saved_state.current_status as saved_status
            , expected._last_ingested_at as expected_last_ingested_at
            , saved_state._last_ingested_at as saved_last_ingested_at
        from expected
        full outer join saved_state
            on expected.transaction_id = saved_state.transaction_id
    )

    , final as (
        select *
        from compared
        where problema is not null
    )

select *
from final
