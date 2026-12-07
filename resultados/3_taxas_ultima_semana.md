# 3_taxas_ultima_semana

```bash
mf query --metrics fee_revenue_brl,settlement_count --start-time 2026-11-09 --end-time 2026-11-15
```

## SQL gerado

```sql
SELECT
  SUM(fee_amount_brl) AS fee_revenue_brl
  , SUM(CASE WHEN settlement_id IS NOT NULL THEN 1 ELSE 0 END) AS settlement_count
FROM "finlend"."marts"."fct_settlements" settlements_src_10000
WHERE DATE_TRUNC('day', settlement_date) BETWEEN '2026-11-09' AND '2026-11-15'
```

## Resultado

```
  fee_revenue_brl    settlement_count
-----------------  ------------------
            537.8                 124
```
