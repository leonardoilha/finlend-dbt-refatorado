/*
    Regra: só existe taxa em risco em venda repassada e desfeita (estorno ou chargeback)
    antes ou depois do repasse; as duas flags nunca são verdadeiras juntas.
*/
with
    transactions as (
        select *
        from {{ ref('fct_transactions') }}
    )

select
    transaction_id
    , current_status
    , is_reversed_before_settlement
    , is_reversed_after_settlement
    , fee_at_risk_brl
from transactions
where (
        fee_at_risk_brl > 0
        and not (is_reversed_before_settlement or is_reversed_after_settlement)
    )
    or (is_reversed_before_settlement and is_reversed_after_settlement)
    or (
        (is_reversed_before_settlement or is_reversed_after_settlement)
        and current_status not in ('refunded', 'chargeback')
    )
