/*
    Reconciliação: fct_transaction_status_history está em dia com int_transaction_status_history?

    O fato é uma tradução linha a linha da int (ADR-0019). Se uma execução do fato falhar
    depois da int, ou o lookback não cobrir o intervalo, o fato fica para trás. Este teste lista
    todo intervalo da int que falta no fato, sobra no fato ou tem o fim (valid_to) atrasado.
    Severidade warn; scripts/reconciliar.py reage com full refresh de
    fct_transaction_status_history+.
*/
{{ config(severity=var('reconciliation_severity', 'warn'), tags=['reconciliation', 'full_scan']) }}

with
    saved_state as (
        select *
        from {{ ref('int_transaction_status_history') }}
    )

    , status_history as (
        select *
        from {{ ref('fct_transaction_status_history') }}
    )

    , compared as (
        select
            coalesce(saved_state.status_interval_id, status_history.status_interval_id) as status_interval_id
            , case
                when status_history.status_interval_id is null then 'faltando_no_fato'
                when saved_state.status_interval_id is null then 'sobrando_no_fato'
                when saved_state._last_ingested_at <> status_history._last_ingested_at
                    or {{ to_business_tz('saved_state.valid_to_utc') }} is distinct from status_history.valid_to_brt
                    then 'fato_atrasado'
            end as problema
        from saved_state
        full outer join status_history
            on saved_state.status_interval_id = status_history.status_interval_id
    )

    , final as (
        select *
        from compared
        where problema is not null
    )

select *
from final
