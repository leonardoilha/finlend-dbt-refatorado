/*
    Regra: o status da linha atual do histórico é o current_status de fct_transactions.
    Os dois modelos são incrementais e independentes; divergência indica erro de janela.
*/
-- full_scan: varre o fato inteiro; fica fora da execução de 15 min (ADR-0018).
{{ config(tags=['full_scan']) }}

with
    transactions as (
        select
            transaction_id
            , current_status
        from {{ ref('fct_transactions') }}
    )

    , current_history as (
        select
            transaction_id
            , status
        from {{ ref('fct_transaction_status_history') }}
        where is_current
    )

select
    transactions.transaction_id
    , transactions.current_status
    , current_history.status as history_status
from transactions
inner join current_history
    on transactions.transaction_id = current_history.transaction_id
where transactions.current_status <> current_history.status
