/*
  Grão: uma linha por (settlement_id, transaction_id). Tabela-ponte que "explode" o array
  transaction_ids. Substitui o JOIN ... IN UNNEST(...) do legado, que no BigQuery vira um
  join sem chave de igualdade (cross join filtrado) entre transações e repasses.
*/
select
    s.settlement_id,
    s.merchant_id,
    t.transaction_id,
    s.settlement_date,
    s._ingested_at
from {{ ref('stg_settlements') }} as s,
     unnest(s.transaction_ids) as t(transaction_id)
