# 5a_clientes_unicos_trimestre

```bash
mf query --metrics unique_customers --start-time 2026-10-01 --end-time 2026-11-20
```

## SQL gerado

```sql
SELECT
  COUNT(DISTINCT case when is_captured then customer_id end) AS unique_customers
FROM "finlend"."marts"."fct_transactions" transactions_src_10000
WHERE DATE_TRUNC('day', created_at_brt) BETWEEN '2026-10-01' AND '2026-11-20'
```

## Resultado

```
  unique_customers
------------------
              1483
```
