/*
  Grão: um merchant, estado atual (SCD tipo 1).
  O nome fantasia muda (no lote 2, 3 merchants ganham o sufixo "Express"). Por isso o nome
  NÃO é copiado para o fato incremental: lá ele ficaria congelado no valor da época da
  carga e quebraria a equivalência com o full refresh. O nome é sempre buscado aqui.
*/
select
    merchant_id,
    trade_name,
    legal_name,
    mcc_code,
    merchant_updated_at_utc
from {{ ref('stg_merchants') }}
