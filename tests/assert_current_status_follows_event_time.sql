/*
    Regra de negócio crítica: o status atual de uma transação é o do evento mais recente
    por updated_at (desempate pela precedência do status), NUNCA o da última linha que
    chegou (_ingested_at). No lote 1, 212 transações teriam status errado se ordenadas por
    chegada (reentregas atrasadas de 'authorized').

    Recalcula o estado de forma independente (row_number sobre a fonte, sem as agregações
    do fato) e compara conjunto de transações + status atual. Também pega perda ou
    duplicação de transações no fato, inclusive após cargas incrementais.
    Ver docs/adr/0003-grao-e-status-atual-por-updated-at.md.
*/
-- full_scan: varre o fato inteiro; fica fora da execução de 15 min (ADR-0018).
{{ config(tags=['full_scan']) }}

with
    status_events as (
        select *
        from {{ ref('stg_transactions__status_events') }}
        where not is_test
    )

    , transactions as (
        select *
        from {{ ref('fct_transactions') }}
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

    , expected as (
        select
            transaction_id
            , status as current_status
        from ranked_events
        where event_rank = 1
    )

    , actual as (
        select
            transaction_id
            , current_status
        from transactions
    )

    , missing_in_fact as (
        select *
        from expected
        except distinct
        select *
        from actual
    )

    , extra_in_fact as (
        select *
        from actual
        except distinct
        select *
        from expected
    )

    , final as (
        select
            'faltando_no_fato' as problema
            , *
        from missing_in_fact

        union all

        select
            'sobrando_no_fato' as problema
            , *
        from extra_in_fact
    )

select *
from final
