/*
    Reconciliação: fct_transactions está em dia com int_transactions?

    O fato é uma tradução linha a linha da int. Na execução de 15 min com limite de partições
    (limit_merge_days, ADR-0018), transações com mais de 35 dias ficam para a execução diária;
    se a diária falhar ou o lookback dela não cobrir o intervalo, o fato fica para trás. Este
    teste lista toda transação da int que falta no fato ou cujo estado no fato está atrasado.
    Severidade warn; scripts/reconciliar.py reage com full refresh de fct_transactions+.
*/
{{ config(severity=var('reconciliation_severity', 'warn'), tags=['reconciliation', 'full_scan']) }}

with
    saved_state as (
        select *
        from {{ ref('int_transactions') }}
    )

    , transactions as (
        select *
        from {{ ref('fct_transactions') }}
    )

    , compared as (
        select
            coalesce(saved_state.transaction_id, transactions.transaction_id) as transaction_id
            , case
                when transactions.transaction_id is null then 'faltando_no_fato'
                when saved_state.transaction_id is null then 'sobrando_no_fato'
                when saved_state._last_ingested_at <> transactions._last_ingested_at
                    or saved_state.current_status <> transactions.current_status
                    then 'fato_atrasado'
                when coalesce(saved_state.settlement_id, '') <> coalesce(transactions.settlement_id, '')
                    then 'repasse_atrasado'
            end as problema
        from saved_state
        full outer join transactions
            on saved_state.transaction_id = transactions.transaction_id
    )

    , final as (
        select *
        from compared
        where problema is not null
    )

select *
from final
