/*
  Regra de negócio: um repasse só cobre transações capturadas. Uma transação repassada
  que nunca foi capturada (só autorizada ou falha) significa dinheiro pago ao merchant
  sem venda efetivada.
*/
select transaction_id, current_status, settlement_id
from {{ ref('fct_transactions') }}
where is_settled
  and not is_captured
