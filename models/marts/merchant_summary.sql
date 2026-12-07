/*
  Grão: um merchant. Resumo histórico (toda a base), substitui o merchant_summary legado.
  Tabela pequena, reconstruída a cada execução a partir do fato incremental.
*/
with tx as (
    select
        merchant_id,
        count(*) filter (where is_captured)              as captured_transactions,
        sum(captured_amount_cents)                        as captured_amount_cents,
        sum(net_amount_cents)                             as net_amount_cents,
        count(*) filter (where is_refunded)               as refunds,
        count(*) filter (where is_chargeback)             as chargebacks,
        min(created_date_brt) filter (where is_captured)  as first_transaction_date_brt,
        max(created_date_brt) filter (where is_captured)  as last_transaction_date_brt
    from {{ ref('fct_transactions') }}
    group by merchant_id
),

fees as (
    select merchant_id, sum(fee_amount_cents) as fee_amount_cents
    from {{ ref('fct_settlements') }}
    group by merchant_id
)

select
    m.merchant_id,
    m.trade_name,
    m.mcc_code,
    coalesce(tx.captured_transactions, 0)                         as captured_transactions,
    {{ cents_to_brl('coalesce(tx.captured_amount_cents, 0)') }}   as captured_tpv_brl,
    {{ cents_to_brl('coalesce(tx.net_amount_cents, 0)') }}        as net_tpv_brl,
    {{ cents_to_brl('coalesce(fees.fee_amount_cents, 0)') }}      as fee_revenue_brl,
    coalesce(tx.refunds, 0)                                       as refunds,
    coalesce(tx.chargebacks, 0)                                   as chargebacks,
    round(coalesce(tx.chargebacks, 0)::double / nullif(tx.captured_transactions, 0), 4)
                                                                  as chargeback_rate,
    tx.first_transaction_date_brt,
    tx.last_transaction_date_brt
from {{ ref('dim_merchants') }} as m
left join tx   on m.merchant_id = tx.merchant_id
left join fees on m.merchant_id = fees.merchant_id
