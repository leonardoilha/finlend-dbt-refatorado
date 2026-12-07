/*
    Grão: uma linha por (settlement_id, transaction_id).
    Tabela-ponte que explode o array transaction_ids. Substitui o JOIN ... IN UNNEST(...)
    do legado, que no BigQuery vira um join sem chave de igualdade (cross join filtrado)
    entre transações e repasses.
    No BigQuery: cross join unnest(settlements.transaction_ids) as transaction_id.
*/
with
    settlements as (
        select *
        from {{ ref('stg_settlements') }}
    )

    , exploded as (
        select
            settlement_id
            , merchant_id
            , unnest(transaction_ids) as transaction_id
            , settlement_date
            , _ingested_at
        from settlements
    )

select *
from exploded
