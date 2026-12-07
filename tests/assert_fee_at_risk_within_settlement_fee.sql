/*
    Regra: a taxa em risco de um repasse nunca passa a taxa do próprio repasse. A divisão é
    proporcional ao valor de cada venda dentro do bruto, então a soma das partes é no máximo
    a taxa inteira. Também garante que a estimativa não reintroduz o fan-out do legado.
    Ver docs/adr/0014-taxa-em-risco-e-repasse-de-venda-estornada.md.
*/
with
    transactions as (
        select *
        from {{ ref('fct_transactions') }}
        where settlement_id is not null
    )

    , settlements as (
        select
            settlement_id
            , fee_amount_brl
        from {{ ref('fct_settlements') }}
    )

    , fee_at_risk_by_settlement as (
        select
            settlement_id
            , sum(fee_at_risk_brl) as fee_at_risk_brl
        from transactions
        group by settlement_id
    )

select
    fee_at_risk_by_settlement.settlement_id
    , fee_at_risk_by_settlement.fee_at_risk_brl
    , settlements.fee_amount_brl
from fee_at_risk_by_settlement
inner join settlements
    on fee_at_risk_by_settlement.settlement_id = settlements.settlement_id
where fee_at_risk_by_settlement.fee_at_risk_brl > settlements.fee_amount_brl + 0.000001
