# 4_estornos_hoje

```bash
mf query --metrics refunded_transactions --group-by metric_time__day --start-time 2026-11-20 --end-time 2026-11-20
```

## SQL gerado

```sql
SELECT
  metric_time__day
  , SUM(__refunded_transactions) AS refunded_transactions
FROM (
  SELECT
    DATE_TRUNC('day', refunded_at_brt) AS metric_time__day
    , case when refunded_at_brt is not null then 1 else 0 end AS __refunded_transactions
  FROM "finlend"."marts"."fct_transactions" transactions_src_10000
  WHERE DATE_TRUNC('day', refunded_at_brt) BETWEEN '2026-11-20' AND '2026-11-20'
) subq_5
GROUP BY
  metric_time__day
```

## Resultado

```
metric_time__day       refunded_transactions
-------------------  -----------------------
2026-11-20T00:00:00                        3
```
