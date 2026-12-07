# 2b_chargeback_trimestre_por_coorte

```bash
mf query --metrics chargeback_rate_by_cohort,chargeback_transactions_by_cohort,captured_transactions --group-by merchant,merchant__trade_name --start-time 2026-10-01 --end-time 2026-11-20 --order -chargeback_rate_by_cohort,merchant
```

## SQL gerado

```sql
WITH cm_5_cte AS (
  SELECT
    subq_4.merchant AS merchant
    , merchants_src_10000.trade_name AS merchant__trade_name
    , SUM(subq_4.__chargeback_transactions_by_cohort) AS chargeback_transactions_by_cohort
    , SUM(subq_4.__captured_transactions) AS captured_transactions
  FROM (
    SELECT
      merchant_id AS merchant
      , case when is_captured then 1 else 0 end AS __captured_transactions
      , case when is_chargeback then 1 else 0 end AS __chargeback_transactions_by_cohort
    FROM "finlend"."marts"."fct_transactions" transactions_src_10000
    WHERE DATE_TRUNC('day', created_at_brt) BETWEEN '2026-10-01' AND '2026-11-20'
  ) subq_4
  LEFT OUTER JOIN
    "finlend"."marts"."dim_merchants" merchants_src_10000
  ON
    subq_4.merchant = merchants_src_10000.merchant_id
  GROUP BY
    subq_4.merchant
    , merchants_src_10000.trade_name
)

SELECT
  COALESCE(subq_12.merchant, subq_13.merchant) AS merchant
  , COALESCE(subq_12.merchant__trade_name, subq_13.merchant__trade_name) AS merchant__trade_name
  , MAX(subq_12.chargeback_rate_by_cohort) AS chargeback_rate_by_cohort
  , MAX(subq_13.chargeback_transactions_by_cohort) AS chargeback_transactions_by_cohort
  , MAX(subq_13.captured_transactions) AS captured_transactions
FROM (
  SELECT
    merchant
    , merchant__trade_name
    , CAST(chargeback_transactions_by_cohort AS DOUBLE) / CAST(NULLIF(captured_transactions, 0) AS DOUBLE) AS chargeback_rate_by_cohort
  FROM cm_5_cte
) subq_12
FULL OUTER JOIN (
  SELECT
    merchant
    , merchant__trade_name
    , chargeback_transactions_by_cohort
    , captured_transactions
  FROM cm_5_cte
) subq_13
ON
  (
    subq_12.merchant__trade_name = subq_13.merchant__trade_name
  ) AND (
    subq_12.merchant = subq_13.merchant
  )
GROUP BY
  COALESCE(subq_12.merchant, subq_13.merchant)
  , COALESCE(subq_12.merchant__trade_name, subq_13.merchant__trade_name)
ORDER BY chargeback_rate_by_cohort DESC, merchant
```

## Resultado

```
merchant    merchant__trade_name      chargeback_rate_by_cohort    chargeback_transactions_by_cohort    captured_transactions
----------  ----------------------  ---------------------------  -----------------------------------  -----------------------
M017        Hortifruti Verde                         0.0291262                                     3                      103
M011        Eletro Mais                              0.0288462                                     3                      104
M016        Sapataria Passo                          0.017094                                      2                      117
M020        Brinquedos Ludo                          0.0131579                                     1                       76
M010        Academia Forma                           0.00990099                                    1                      101
M001        Padaria Sol                              0.00961538                                    1                      104
M007        Livraria Saber                           0.00961538                                    1                      104
M013        Bike Point                               0.00900901                                    1                      111
M002        Mercado Bom Preco                        0                                             0                      115
M003        Farmacia Vida                            0                                             0                      103
M004        Loja Estilo                              0                                             0                      109
M005        Pet Amigo                                0                                             0                       87
M006        Auto Pecas Rota                          0                                             0                      116
M008        Cafe Central                             0                                             0                       96
M009        Otica Visao                              0                                             0                      101
M012        Doceria Mel                              0                                             0                      114
M014        Floricultura Rosa                        0                                             0                      105
M015        Moveis Lar                               0                                             0                      102
M018        Papelaria Traco                          0                                             0                      100
M019        Barbearia Navalha                        0                                             0                      105
```
