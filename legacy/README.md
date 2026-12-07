# Código legado (snapshot original)

Cópia literal do projeto herdado, como veio no enunciado. Não é lido pelo dbt
(fica fora de `model-paths`). Serve de referência para o diagnóstico em
[`docs/diagnostico.md`](../docs/diagnostico.md).

Para medir os problemas sobre o lote 1, existe uma versão adaptada ao DuckDB em
`models/legacy/` (desligada por padrão). As únicas mudanças foram de dialeto:

| BigQuery (original)                         | DuckDB (adaptado)                                  |
|---------------------------------------------|----------------------------------------------------|
| `CURRENT_TIMESTAMP()`                       | `current_timestamp`                                |
| `t.transaction_id IN UNNEST(s.transaction_ids)` | `list_contains(s.transaction_ids, t.transaction_id)` |
| `ref('stg_transactions')` etc.              | `ref('legacy_stg_transactions')` etc. (evita colisão de nomes) |
| `partition_by={...}` (dict do BigQuery)    | `partition_by=none` fora do BigQuery: o dbt-duckdb atual recusa o dict e o legado nem compila |

Para rodar: `dbt run --select tag:legacy --vars '{enable_legacy: true}'`.
