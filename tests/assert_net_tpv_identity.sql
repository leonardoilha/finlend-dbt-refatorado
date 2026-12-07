-- TPV líquido = capturado - estornado/contestado, por merchant (consistência das medidas).
select merchant_id
from {{ ref('fct_transactions') }}
group by merchant_id
having sum(net_amount_cents) <> sum(captured_amount_cents) - sum(reversed_amount_cents)
