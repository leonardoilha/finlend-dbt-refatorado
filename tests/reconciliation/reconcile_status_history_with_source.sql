/*
    Reconciliação semanal do histórico de status: todo evento distinto da fonte
    (transação, status, updated_at) existe como intervalo em fct_transaction_status_history,
    e o histórico não tem intervalo sem evento na fonte.

    Mesmo motivo do teste de int_transactions: o histórico também é incremental por
    _ingested_at e perderia uma linha que chegasse antes da marca d'água menos 3h.
    Severidade warn; scripts/reconciliar.py reage com full refresh do histórico (ADR-0016).
*/
{{ config(severity=var('reconciliation_severity', 'warn'), tags=['reconciliation', 'full_scan']) }}

with
    status_events as (
        select *
        from {{ ref('stg_transactions__status_events') }}
        where not is_test
    )

    , status_history as (
        select *
        from {{ ref('fct_transaction_status_history') }}
    )

    , expected as (
        select distinct
            transaction_id
            , status
            , status_changed_at_utc as valid_from_utc
        from status_events
    )

    , actual as (
        select
            transaction_id
            , status
            , valid_from_utc
        from status_history
    )

    , missing_in_history as (
        select *
        from expected
        except distinct
        select *
        from actual
    )

    , extra_in_history as (
        select *
        from actual
        except distinct
        select *
        from expected
    )

    , final as (
        select
            'faltando_no_historico' as problema
            , *
        from missing_in_history

        union all

        select
            'sobrando_no_historico' as problema
            , *
        from extra_in_history
    )

select *
from final
