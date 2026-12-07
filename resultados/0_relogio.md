# 0_relogio

```bash
mf query --group-by reference__as_of_brt,reference__today_brt,reference__previous_week_start,reference__previous_week_end,reference__previous_month_start,reference__previous_month_end,reference__current_quarter_start
```

## SQL gerado

```sql
SELECT
  as_of_brt AS reference__as_of_brt
  , today_brt AS reference__today_brt
  , previous_week_start AS reference__previous_week_start
  , previous_week_end AS reference__previous_week_end
  , previous_month_start AS reference__previous_month_start
  , previous_month_end AS reference__previous_month_end
  , current_quarter_start AS reference__current_quarter_start
FROM "finlend"."marts"."rpt_reference_dates" reference_dates_src_10000
GROUP BY
  as_of_brt
  , today_brt
  , previous_week_start
  , previous_week_end
  , previous_month_start
  , previous_month_end
  , current_quarter_start
```

## Resultado

```
reference__as_of_brt        reference__today_brt    reference__previous_week_start    reference__previous_week_end    reference__previous_month_start    reference__previous_month_end    reference__current_quarter_start
--------------------------  ----------------------  --------------------------------  ------------------------------  ---------------------------------  -------------------------------  ----------------------------------
2026-11-20T11:49:23.371419  2026-11-20T00:00:00     2026-11-09T00:00:00               2026-11-15T00:00:00             2026-10-01T00:00:00                2026-10-31T00:00:00              2026-10-01T00:00:00
```
