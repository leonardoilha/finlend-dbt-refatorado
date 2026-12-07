# 5b_clientes_unicos_por_merchant

```bash
mf query --metrics unique_customers --group-by merchant,merchant__trade_name --start-time 2026-10-01 --end-time 2026-11-20 --order merchant
```

## SQL gerado

```sql
SELECT
  subq_3.merchant AS merchant
  , merchants_src_10000.trade_name AS merchant__trade_name
  , COUNT(DISTINCT subq_3.__unique_customers) AS unique_customers
FROM (
  SELECT
    merchant_id AS merchant
    , case when is_captured then customer_id end AS __unique_customers
  FROM "finlend"."marts"."fct_transactions" transactions_src_10000
  WHERE DATE_TRUNC('day', created_at_brt) BETWEEN '2026-10-01' AND '2026-11-20'
) subq_3
LEFT OUTER JOIN
  "finlend"."marts"."dim_merchants" merchants_src_10000
ON
  subq_3.merchant = merchants_src_10000.merchant_id
GROUP BY
  subq_3.merchant
  , merchants_src_10000.trade_name
ORDER BY merchant
```

## Resultado

```
merchant    merchant__trade_name      unique_customers
----------  ----------------------  ------------------
M001        Padaria Sol                            103
M002        Mercado Bom Preco                      110
M003        Farmacia Vida                           99
M004        Loja Estilo                            108
M005        Pet Amigo                               87
M006        Auto Pecas Rota                        115
M007        Livraria Saber                         103
M008        Cafe Central                            96
M009        Otica Visao                             98
M010        Academia Forma                         101
M011        Eletro Mais                            101
M012        Doceria Mel                            112
M013        Bike Point                             107
M014        Floricultura Rosa                      101
M015        Moveis Lar                             101
M016        Sapataria Passo                        116
M017        Hortifruti Verde                       100
M018        Papelaria Traco                         98
M019        Barbearia Navalha                      101
M020        Brinquedos Ludo                         75
```
