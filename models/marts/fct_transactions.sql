/*
    fct_transactions
    Grão: uma linha por transação (transaction_id), no estado mais recente conhecido.
    Exclui transações de teste. Modelo fato principal; incremental.

    Como funciona
    -------------
    O estado de uma transação é uma "dobra" dos seus eventos de status com agregações
    associativas e idempotentes:
        - atributos imutáveis (merchant, cliente, valor, created_at): min()
        - status atual: arg_max(status, (updated_at, precedência)) -> ordena por updated_at,
          nunca pela ordem de chegada
        - momento de cada status (captured_at, refunded_at...): min(updated_at) filtrado
        - _last_ingested_at: max(_ingested_at)

    Por serem associativas, dobrar (estado já salvo + eventos novos) dá exatamente o mesmo
    resultado que dobrar todos os eventos desde o início. Por serem idempotentes, reler um
    evento (reentrega do ingestor ou sobreposição da janela) não muda nada. É isso que garante
    a invariante incremental == full refresh (provada por scripts/provar_invariante.py).

    Execução incremental
    --------------------
    1. Eventos novos: _ingested_at > max(_last_ingested_at) salvo - lookback.
    2. Transações afetadas = as que têm eventos novos + as que ganharam repasse novo
       (stg_settlement_transactions._ingested_at > max(_settlement_ingested_at) - lookback).
    3. O estado salvo dessas transações é lido de {{ this }}, combinado com os eventos novos
       e regravado (delete+insert no DuckDB; merge no BigQuery) pela chave transaction_id.

    A janela é sobre _ingested_at, não sobre created_at: uma linha atrasada (created_at de
    dias atrás) entra normalmente porque o _ingested_at dela é novo.
    Decisões: docs/adr/0003-grao-e-status-atual-por-updated-at.md e
    docs/adr/0006-incremental-por-ingested-at.md.
*/
{{
    config(
        materialized='incremental'
        , unique_key='transaction_id'
        , incremental_strategy=('merge' if target.type == 'bigquery' else 'delete+insert')
        , on_schema_change='fail'
        , partition_by=(
            {'field': 'created_date_brt', 'data_type': 'date', 'granularity': 'day'}
            if target.type == 'bigquery' else none
        )
        , cluster_by=(
            ['merchant_id', 'payment_method', 'current_status']
            if target.type == 'bigquery' else none
        )
    )
}}

{%- set lookback = var('incremental_lookback_hours') %}
{%- set status_cols = ['authorized', 'captured', 'failed', 'refunded', 'chargeback'] %}

with
    -- Marcas d'água. No full refresh não há estado salvo e a janela começa em 1900.
    watermarks as (
        {%- if is_incremental() %}
        select
            coalesce(max(_last_ingested_at), timestamp '1900-01-01')
                - interval '{{ lookback }} hours' as tx_watermark
            , coalesce(max(_settlement_ingested_at), timestamp '1900-01-01')
                - interval '{{ lookback }} hours' as settlement_watermark
        from {{ this }}
        {%- else %}
        select
            timestamp '1900-01-01' as tx_watermark
            , timestamp '1900-01-01' as settlement_watermark
        {%- endif %}
    )

    , status_events as (
        select *
        from {{ ref('stg_transactions__status_events') }}
    )

    , settlement_transactions as (
        select *
        from {{ ref('stg_settlement_transactions') }}
    )

    , new_events as (
        select *
        from status_events
        where not is_test
            and _ingested_at > (select tx_watermark from watermarks)
    )

    -- Estado parcial calculado só com os eventos novos (mesmo formato do estado salvo).
    , new_partials as (
        select
            transaction_id
            , min(merchant_id) as merchant_id
            , min(customer_id) as customer_id
            , min(payment_method) as payment_method
            , min(acquirer) as acquirer
            , min(card_brand) as card_brand
            , min(installments) as installments
            , min(amount_cents) as amount_cents
            , min(created_at_utc) as created_at_utc
            , arg_max(status, struct_pack(t := status_changed_at_utc, r := status_rank)) as current_status
            , max(status_changed_at_utc) as last_status_changed_at_utc
            {%- for s in status_cols %}
            , min(case when status = '{{ s }}' then status_changed_at_utc end) as {{ s }}_at_utc
            {%- endfor %}
            , min(_ingested_at) as _first_ingested_at
            , max(_ingested_at) as _last_ingested_at
        from new_events
        group by transaction_id
    )

    {%- if is_incremental() %}

    , affected_transactions as (
        select transaction_id
        from new_partials

        union

        select transaction_id
        from settlement_transactions
        where _ingested_at > (select settlement_watermark from watermarks)
    )

    , existing_partials as (
        select
            transaction_id
            , merchant_id
            , customer_id
            , payment_method
            , acquirer
            , card_brand
            , installments
            , amount_cents
            , created_at_utc
            , current_status
            , last_status_changed_at_utc
            {%- for s in status_cols %}
            , {{ s }}_at_utc
            {%- endfor %}
            , _first_ingested_at
            , _last_ingested_at
        from {{ this }}
        where transaction_id in (select transaction_id from affected_transactions)
    )
    {%- endif %}

    , all_partials as (
        select *
        from new_partials
        {%- if is_incremental() %}

        union all

        select *
        from existing_partials
        {%- endif %}
    )

    -- Combina estados parciais. Mesmas funções da etapa anterior: associativas e idempotentes.
    , combined as (
        select
            transaction_id
            , min(merchant_id) as merchant_id
            , min(customer_id) as customer_id
            , min(payment_method) as payment_method
            , min(acquirer) as acquirer
            , min(card_brand) as card_brand
            , min(installments) as installments
            , min(amount_cents) as amount_cents
            , min(created_at_utc) as created_at_utc
            , arg_max(
                current_status
                , struct_pack(t := last_status_changed_at_utc, r := {{ status_rank('current_status') }})
            ) as current_status
            , max(last_status_changed_at_utc) as last_status_changed_at_utc
            {%- for s in status_cols %}
            , min({{ s }}_at_utc) as {{ s }}_at_utc
            {%- endfor %}
            , min(_first_ingested_at) as _first_ingested_at
            , max(_last_ingested_at) as _last_ingested_at
        from all_partials
        group by transaction_id
    )

    -- Repasse da transação. Busca na ponte inteira: o repasse pode ter chegado ANTES da
    -- transação (no lote 1 há 17 transações cujo repasse chega antes delas).
    , settlement_links as (
        select
            transaction_id
            , settlement_id
            , settlement_date
            , _ingested_at as _settlement_ingested_at
        from settlement_transactions
        {%- if is_incremental() %}
        where transaction_id in (select transaction_id from combined)
        {%- endif %}
    )

    , final as (
        select
            combined.transaction_id
            , combined.merchant_id
            , combined.customer_id
            , combined.payment_method
            , combined.acquirer
            , combined.card_brand
            , combined.installments

            , combined.amount_cents
            , {{ cents_to_brl('combined.amount_cents') }} as amount_brl

            , combined.current_status
            , combined.captured_at_utc is not null as is_captured
            , combined.current_status = 'refunded' as is_refunded
            , combined.current_status = 'chargeback' as is_chargeback

            -- Valores monetários por estado atual (estorno e chargeback considerados
            -- integrais: a fonte não traz valor parcial).
            , case
                when combined.captured_at_utc is not null then combined.amount_cents
                else 0
            end as captured_amount_cents
            , case
                when combined.current_status in ('refunded', 'chargeback') then combined.amount_cents
                else 0
            end as reversed_amount_cents
            , case
                when combined.current_status = 'captured' then combined.amount_cents
                else 0
            end as net_amount_cents
            , {{ cents_to_brl("case when combined.current_status = 'captured' then combined.amount_cents else 0 end") }} as net_amount_brl

            -- Tempo: UTC (fonte) e horário de Brasília (negócio).
            , combined.created_at_utc
            , {{ to_business_tz('combined.created_at_utc') }} as created_at_brt
            , {{ to_business_date('combined.created_at_utc') }} as created_date_brt
            {%- for s in status_cols %}
            , combined.{{ s }}_at_utc
            , {{ to_business_tz('combined.' ~ s ~ '_at_utc') }} as {{ s }}_at_brt
            {%- endfor %}
            , combined.last_status_changed_at_utc

            , settlement_links.settlement_id
            , settlement_links.settlement_date
            , settlement_links.settlement_id is not null as is_settled

            , combined._first_ingested_at
            , combined._last_ingested_at
            , settlement_links._settlement_ingested_at
        from combined
        left join settlement_links
            on combined.transaction_id = settlement_links.transaction_id
    )

select *
from final
