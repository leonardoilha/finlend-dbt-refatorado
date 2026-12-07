/*
    Grão: um merchant. Resumo histórico (toda a base), substitui o merchant_summary legado.
    Tabela pequena, reconstruída a cada execução a partir do fato incremental.
*/
with
    merchants as (
        select *
        from {{ ref('dim_merchants') }}
    )

    , transactions as (
        select *
        from {{ ref('fct_transactions') }}
    )

    , settlements as (
        select *
        from {{ ref('fct_settlements') }}
    )

    , transactions_by_merchant as (
        select
            merchant_id
            , count(case when is_captured then 1 end) as captured_transactions
            , sum(captured_amount_cents) as captured_amount_cents
            , sum(net_amount_cents) as net_amount_cents
            , count(case when is_refunded then 1 end) as refunds
            , count(case when is_chargeback then 1 end) as chargebacks
            , min(case when is_captured then created_date_brt end) as first_transaction_date_brt
            , max(case when is_captured then created_date_brt end) as last_transaction_date_brt
        from transactions
        group by merchant_id
    )

    , fees_by_merchant as (
        select
            merchant_id
            , sum(fee_amount_cents) as fee_amount_cents
        from settlements
        group by merchant_id
    )

    , final as (
        select
            merchants.merchant_id
            , merchants.trade_name
            , merchants.mcc_code
            , coalesce(transactions_by_merchant.captured_transactions, 0) as captured_transactions
            , {{ cents_to_brl('coalesce(transactions_by_merchant.captured_amount_cents, 0)') }} as captured_tpv_brl
            , {{ cents_to_brl('coalesce(transactions_by_merchant.net_amount_cents, 0)') }} as net_tpv_brl
            , {{ cents_to_brl('coalesce(fees_by_merchant.fee_amount_cents, 0)') }} as fee_revenue_brl
            , coalesce(transactions_by_merchant.refunds, 0) as refunds
            , coalesce(transactions_by_merchant.chargebacks, 0) as chargebacks
            , round(
                {{ safe_divide('coalesce(transactions_by_merchant.chargebacks, 0)', 'transactions_by_merchant.captured_transactions') }}
                , 4
            ) as chargeback_rate
            , transactions_by_merchant.first_transaction_date_brt
            , transactions_by_merchant.last_transaction_date_brt
        from merchants
        left join transactions_by_merchant
            on merchants.merchant_id = transactions_by_merchant.merchant_id
        left join fees_by_merchant
            on merchants.merchant_id = fees_by_merchant.merchant_id
    )

select *
from final
