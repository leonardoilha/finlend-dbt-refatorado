/*
    Regra de negócio: TPV líquido = capturado - estornado/contestado, por merchant
    (consistência das medidas do fato).
*/
with
    transactions as (
        select *
        from {{ ref('fct_transactions') }}
    )

    , by_merchant as (
        select
            merchant_id
            , sum(net_amount_cents) as net_amount_cents
            , sum(captured_amount_cents) as captured_amount_cents
            , sum(reversed_amount_cents) as reversed_amount_cents
        from transactions
        group by merchant_id
    )

select merchant_id
from by_merchant
where net_amount_cents <> captured_amount_cents - reversed_amount_cents
