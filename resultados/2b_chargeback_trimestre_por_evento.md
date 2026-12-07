# 2b_chargeback_trimestre_por_evento

```bash
mf query --metrics chargeback_rate_by_event,chargebacks_registered,captured_transactions --group-by merchant,merchant__trade_name --start-time 2026-10-01 --end-time 2026-11-20 --order -chargeback_rate_by_event,merchant
```

## SQL gerado

```sql
WITH rss_10004_cte AS (
  SELECT
    case when is_captured then 1 else 0 end AS __captured_transactions
    , case when chargeback_at_brt is not null then 1 else 0 end AS __chargebacks_registered
    , DATE_TRUNC('day', created_at_brt) AS created_at_brt__day
    , DATE_TRUNC('day', chargeback_at_brt) AS chargeback_at_brt__day
    , merchant_id AS merchant
  FROM "finlend"."marts"."fct_transactions" transactions_src_10000
)

, rss_10001_cte AS (
  SELECT
    trade_name
    , merchant_id AS merchant
  FROM "finlend"."marts"."dim_merchants" merchants_src_10000
)

, cm_3_cte AS (
  SELECT
    subq_4.merchant AS merchant
    , rss_10001_cte.trade_name AS merchant__trade_name
    , SUM(subq_4.__chargebacks_registered) AS chargebacks_registered
  FROM (
    SELECT
      merchant
      , __chargebacks_registered
    FROM rss_10004_cte
    WHERE chargeback_at_brt__day BETWEEN '2026-10-01' AND '2026-11-20'
  ) subq_4
  LEFT OUTER JOIN
    rss_10001_cte
  ON
    subq_4.merchant = rss_10001_cte.merchant
  GROUP BY
    subq_4.merchant
    , rss_10001_cte.trade_name
)

, cm_4_cte AS (
  SELECT
    subq_14.merchant AS merchant
    , rss_10001_cte.trade_name AS merchant__trade_name
    , SUM(subq_14.__captured_transactions) AS captured_transactions
  FROM (
    SELECT
      merchant
      , __captured_transactions
    FROM rss_10004_cte
    WHERE created_at_brt__day BETWEEN '2026-10-01' AND '2026-11-20'
  ) subq_14
  LEFT OUTER JOIN
    rss_10001_cte
  ON
    subq_14.merchant = rss_10001_cte.merchant
  GROUP BY
    subq_14.merchant
    , rss_10001_cte.trade_name
)

SELECT
  COALESCE(subq_22.merchant, cm_3_cte.merchant, cm_4_cte.merchant) AS merchant
  , COALESCE(subq_22.merchant__trade_name, cm_3_cte.merchant__trade_name, cm_4_cte.merchant__trade_name) AS merchant__trade_name
  , MAX(CAST(subq_22.chargebacks_registered AS DOUBLE) / CAST(NULLIF(subq_22.captured_transactions, 0) AS DOUBLE)) AS chargeback_rate_by_event
  , MAX(cm_3_cte.chargebacks_registered) AS chargebacks_registered
  , MAX(cm_4_cte.captured_transactions) AS captured_transactions
FROM (
  SELECT
    COALESCE(cm_3_cte.merchant, cm_4_cte.merchant) AS merchant
    , COALESCE(cm_3_cte.merchant__trade_name, cm_4_cte.merchant__trade_name) AS merchant__trade_name
    , MAX(cm_3_cte.chargebacks_registered) AS chargebacks_registered
    , MAX(cm_4_cte.captured_transactions) AS captured_transactions
  FROM cm_3_cte
  FULL OUTER JOIN
    cm_4_cte
  ON
    (
      cm_3_cte.merchant__trade_name = cm_4_cte.merchant__trade_name
    ) AND (
      cm_3_cte.merchant = cm_4_cte.merchant
    )
  GROUP BY
    COALESCE(cm_3_cte.merchant, cm_4_cte.merchant)
    , COALESCE(cm_3_cte.merchant__trade_name, cm_4_cte.merchant__trade_name)
) subq_22
FULL OUTER JOIN
  cm_3_cte
ON
  (
    subq_22.merchant__trade_name = cm_3_cte.merchant__trade_name
  ) AND (
    subq_22.merchant = cm_3_cte.merchant
  )
FULL OUTER JOIN
  cm_4_cte
ON
  (
    COALESCE(subq_22.merchant__trade_name, cm_3_cte.merchant__trade_name) = cm_4_cte.merchant__trade_name
  ) AND (
    COALESCE(subq_22.merchant, cm_3_cte.merchant) = cm_4_cte.merchant
  )
GROUP BY
  COALESCE(subq_22.merchant, cm_3_cte.merchant, cm_4_cte.merchant)
  , COALESCE(subq_22.merchant__trade_name, cm_3_cte.merchant__trade_name, cm_4_cte.merchant__trade_name)
ORDER BY chargeback_rate_by_event DESC, merchant
```

## Resultado

```
merchant    merchant__trade_name      chargeback_rate_by_event    chargebacks_registered    captured_transactions
----------  ----------------------  --------------------------  ------------------------  -----------------------
M003        Farmacia Vida                           0.0679612                          7                      103
M017        Hortifruti Verde                        0.0485437                          5                      103
M020        Brinquedos Ludo                         0.0394737                          3                       76
M011        Eletro Mais                             0.0384615                          4                      104
M016        Sapataria Passo                         0.034188                           4                      117
M010        Academia Forma                          0.029703                           3                      101
M006        Auto Pecas Rota                         0.0172414                          2                      116
M001        Padaria Sol                             0.00961538                         1                      104
M007        Livraria Saber                          0.00961538                         1                      104
M013        Bike Point                              0.00900901                         1                      111
M002        Mercado Bom Preco                                                                                 115
M004        Loja Estilo                                                                                       109
M005        Pet Amigo                                                                                          87
M008        Cafe Central                                                                                       96
M009        Otica Visao                                                                                       101
M012        Doceria Mel                                                                                       114
M014        Floricultura Rosa                                                                                 105
M015        Moveis Lar                                                                                        102
M018        Papelaria Traco                                                                                   100
M019        Barbearia Navalha                                                                                 105
```
