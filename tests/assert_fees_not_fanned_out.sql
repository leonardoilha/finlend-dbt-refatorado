/*
  Regra de negócio: a receita de taxas é contada uma vez por repasse. O legado repetia a
  taxa do repasse em cada transação coberta e quase triplicava o total (R$ 29,5 mil contra
  R$ 10,1 mil reais no lote 1). Compara a fonte deduplicada com o fato e o resumo por merchant.
*/
with fonte as (
    select sum(fee_amount_cents) as fee_cents from {{ ref('stg_settlements') }}
),
fato as (
    select sum(fee_amount_cents) as fee_cents from {{ ref('fct_settlements') }}
),
resumo as (
    select cast(round(sum(fee_revenue_brl) * 100) as bigint) as fee_cents from {{ ref('merchant_summary') }}
)
select fonte.fee_cents as fonte, fato.fee_cents as fato, resumo.fee_cents as resumo
from fonte, fato, resumo
where fonte.fee_cents <> fato.fee_cents
   or fonte.fee_cents <> resumo.fee_cents
