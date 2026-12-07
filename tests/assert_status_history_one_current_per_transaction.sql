/*
    Regra: toda transação do fato tem exatamente uma linha atual no histórico
    (nem zero, nem duas).
*/
with
    transactions as (
        select transaction_id
        from {{ ref('fct_transactions') }}
    )

    , history as (
        select *
        from {{ ref('fct_transaction_status_history') }}
    )

    , current_rows as (
        select
            transaction_id
            , count(case when is_current then 1 end) as current_count
        from history
        group by transaction_id
    )

select
    transactions.transaction_id
    , coalesce(current_rows.current_count, 0) as current_count
from transactions
left join current_rows
    on transactions.transaction_id = current_rows.transaction_id
where coalesce(current_rows.current_count, 0) <> 1
