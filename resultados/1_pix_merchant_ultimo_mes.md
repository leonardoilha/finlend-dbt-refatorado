# 1_pix_merchant_ultimo_mes

```bash
mf query --metrics captured_transactions,captured_tpv_brl --group-by merchant,merchant__trade_name --where "{{ Entity('merchant') }} = 'M002' AND {{ Dimension('transaction__payment_method') }} = 'pix'" --start-time 2026-10-01 --end-time 2026-10-31
```

## SQL gerado

```sql
SELECT
  merchant
  , merchant__trade_name
  , SUM(captured_transactions) AS captured_transactions
  , SUM(captured_tpv_brl) AS captured_tpv_brl
FROM (
  SELECT
    subq_4.merchant AS merchant
    , subq_4.transaction__payment_method AS transaction__payment_method
    , merchants_src_10000.trade_name AS merchant__trade_name
    , subq_4.__captured_transactions AS captured_transactions
    , subq_4.__captured_tpv_brl AS captured_tpv_brl
  FROM (
    SELECT
      merchant_id AS merchant
      , payment_method AS transaction__payment_method
      , case when is_captured then 1 else 0 end AS __captured_transactions
      , case when is_captured then amount_brl else 0 end AS __captured_tpv_brl
    FROM "finlend"."marts"."fct_transactions" transactions_src_10000
    WHERE DATE_TRUNC('day', created_at_brt) BETWEEN '2026-10-01' AND '2026-10-31'
  ) subq_4
  LEFT OUTER JOIN
    "finlend"."marts"."dim_merchants" merchants_src_10000
  ON
    subq_4.merchant = merchants_src_10000.merchant_id
) subq_8
WHERE merchant = 'M002' AND transaction__payment_method = 'pix'
GROUP BY
  merchant
  , merchant__trade_name
```

## Resultado

```
merchant    merchant__trade_name      captured_transactions    captured_tpv_brl
----------  ----------------------  -----------------------  ------------------
M002        Mercado Bom Preco                            24             2120.53
```
