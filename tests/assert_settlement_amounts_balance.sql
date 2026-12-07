-- Regra de negócio: em todo repasse, bruto - taxa = líquido (em centavos, sem arredondamento).
select settlement_id, gross_amount_cents, fee_amount_cents, net_amount_cents
from {{ ref('fct_settlements') }}
where gross_amount_cents - fee_amount_cents <> net_amount_cents
