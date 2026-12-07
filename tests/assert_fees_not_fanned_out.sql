/*
    Regra de negócio: a receita de taxas é contada uma vez por repasse. O legado repetia a
    taxa do repasse em cada transação coberta e quase triplicava o total (R$ 29,5 mil contra
    R$ 10,1 mil no lote 1). Compara a fonte deduplicada com o fato e o resumo por merchant.
    Ver docs/adr/0004-receita-de-taxas-no-grao-do-repasse.md.
*/
with
    source_fees as (
        select sum(fee_amount_cents) as fee_cents
        from {{ ref('stg_settlements') }}
    )

    , fact_fees as (
        select sum(fee_amount_cents) as fee_cents
        from {{ ref('fct_settlements') }}
    )

    , summary_fees as (
        select cast(round(sum(fee_revenue_brl) * 100) as bigint) as fee_cents
        from {{ ref('merchant_summary') }}
    )

    , final as (
        select
            source_fees.fee_cents as fonte
            , fact_fees.fee_cents as fato
            , summary_fees.fee_cents as resumo
        from source_fees
        cross join fact_fees
        cross join summary_fees
    )

select *
from final
where fonte <> fato
    or fonte <> resumo
