# ADR-0013: Mesmo código para DuckDB e BigQuery, com macros de dialeto

- **Status:** Aceita
- **Data:** 2026-12-07
- **Etapa do desafio:** transversal (Partes 2 e 4)
- **Decisores:** Leonardo

## Contexto

O enunciado diz: "Escreva SQL que funcione no DuckDB e registre como ele ficaria no BigQuery
onde a diferença importar (particionamento, clustering, custo)". O avaliador roda em DuckDB; a
produção da FinLend é BigQuery. Na revisão do código da marca d'água achamos um trecho que só
rodava no DuckDB (`interval '3 hours'`), e o levantamento mostrou 12 tipos de trecho assim,
espalhados por 11 modelos e testes.

Dois deles mudariam número **sem dar erro** numa tradução literal:
- `date_trunc(d, week)` no BigQuery começa a semana no **domingo**: a "última semana" do lote 1
  viraria 08 a 14/11 em vez de 09 a 15/11 (pergunta 3).
- `md5()` devolve bytes no BigQuery e texto no DuckDB (chave do histórico).

## Decisão

O **mesmo código** compila para os dois bancos. Cada diferença de dialeto vira uma macro com
`adapter.dispatch` (`default__` = DuckDB, `bigquery__` = BigQuery) em `macros/cross_db.sql`,
`macros/timezone.sql` e `macros/status.sql`:

| Trecho só DuckDB | Macro | BigQuery |
|---|---|---|
| `arg_max(v, struct_pack(...))` | `arg_max_by` | `array_agg(v ignore nulls order by ... desc limit 1)[safe_offset(0)]` |
| `date_trunc('week', d)` | `period_start` | `date_trunc(d, week(monday))` |
| `ts - interval '3 hours'` | `subtract_hours` | `timestamp_sub(ts, interval 3 hour)` |
| `json_extract_string` | `json_text` | `json_value` |
| `len(arr)` | `array_size` | `array_length` |
| `select unnest(arr)` | `cross_join_unnest` | `cross join unnest(arr) as alias` |
| `x::double / nullif(y, 0)` | `safe_divide` | `safe_divide(x, y)` |
| `generate_series` | `day_spine` | `unnest(generate_date_array(...))` |
| `cast(x as decimal(18,2))` | `cents_to_brl` | `cast(x as numeric)` |
| `md5(... as varchar)` | `dbt.hash` + `dbt.concat` (nativas do dbt) | `to_hex(md5(...))` |
| `count(*) filter (where c)` | SQL padrão: `count(case when c then 1 end)` | igual |
| `union` / `except` | SQL padrão: `union distinct` / `except distinct` | igual |

**Validação sem BigQuery:** `scripts/validar_bigquery.py` compila o projeto com o adaptador
bigquery (conexão falsa, sem credenciais), nos modos primeira carga e incremental, e confere o
SQL gerado com o parser do sqlglot (dialeto BigQuery) e com uma lista de tokens proibidos. Roda
na CI como job separado.

## Alternativas consideradas

| Alternativa | Por que foi descartada |
|---|---|
| Só DuckDB, BigQuery apenas no README (recomendação inicial) | Atende o enunciado ao pé da letra, mas Leonardo preferiu o código pronto para produção. A recomendação foi registrada; a escolha é dele |
| `{% if target.type == 'bigquery' %}` dentro dos modelos | Espalha dialeto pelos modelos; o dispatch concentra tudo em macros testáveis e é o padrão do dbt |
| Macros prontas do `dbt_utils` / `dbt.date_spine` | `dbt.date_spine` consulta o banco já na compilação (impede validar sem conexão); o `dbt_utils` não cobre `arg_max` nem a semana de segunda |
| Dois projetos (DuckDB e BigQuery) | Divergência garantida |
| Executar num BigQuery de verdade | Sem conta no desafio; fica como próximo passo |

## Consequências

- **Positivas:** o projeto compila para produção; as pegadinhas silenciosas (semana, `md5`) estão
  resolvidas no código; a CI impede reintroduzir sintaxe só de DuckDB.
- **Negativas:** mais macros para ler. A validação é de **sintaxe e dialeto**, não de execução:
  tipos (por exemplo, `numeric` × `decimal(18,2)`) e desempenho só se confirmam rodando no
  BigQuery. O script depende de internals do dbt-bigquery para simular a conexão.

## Critério de sucesso

1. DuckDB sem mudança: todas as tabelas de marts e staging idênticas à `main` (valores, colunas
   e tipos), invariante OK, as 5 perguntas sem diferença em `resultados/`.
2. `validar_bigquery.py`: 95 arquivos por modo, 0 problemas.
3. O validador acusa a `main` antiga (antes das macros): 14 problemas na primeira carga e 17
   no incremental, incluindo os dois erros de sintaxe (`union` e `except` sem `distinct`).

Os três foram verificados em 2026-12-07.

## Definition of done

- [x] Macros de dialeto e modelos/testes ajustados.
- [x] Comparação com a `main` sem diferença no DuckDB; invariante OK.
- [x] `scripts/validar_bigquery.py` + `requirements-bigquery.txt` + job na CI.
- [x] README atualizado.
- [ ] Primeira execução num BigQuery real (fora do escopo do desafio).

## Plano de execução

1. [x] Levantar os trechos específicos do DuckDB.
2. [x] Criar as macros e trocar nos modelos e testes.
3. [x] Validar no DuckDB contra a `main`.
4. [x] Compilar para BigQuery sem conexão e validar sintaxe e dialeto.
5. [x] Provar que o validador pega os problemas antigos.
6. [ ] Quando houver projeto GCP: `dbt build --target bq` num dataset de teste.

## Suposições

> ⚠️ **Suposição:** `metadata` chega no BigQuery como `JSON` ou `STRING`; `json_value` funciona
> nos dois.
>
> ⚠️ **Suposição:** `numeric` (escala 9) é aceitável para reais no BigQuery; no DuckDB o tipo
> continua `decimal(18,2)`.

## Referências

- `macros/cross_db.sql`, `scripts/validar_bigquery.py`, README Parte 4.
