# Instruções para assistentes de IA neste repositório

- Antes de mudar um modelo, leia o ADR da área em `docs/adr/` e o mapa em `docs/roadmap_decisoes.md`.
- Estilo de código: `docs/adr/0002-codestyle-academy-dbt.md` (CTEs com vírgula à esquerda, `final` no fim, um `.yml` por modelo, `data_tests`). Não reformate `models/legacy/` nem `legacy/`.
- Camadas (medalhão, ADR-0019): staging = bronze (só lê sources), intermediate = prata (`*_utc` e estado dos incrementais), marts = ouro (só leem intermediate ou outro mart; datas em Brasília, `*_brt`, ADR-0015). `python scripts/checar_camadas.py` precisa passar.
- Nomes de coluna seguem a convenção de sufixos do README (`_cents`, `_brl`, `_utc`, `_brt`); não use prefixos `vl_`/`nk_` (ADR-0011).
- Toda mudança em marts precisa passar em `dbt build` (lote 1) e `python scripts/provar_invariante.py` (inclui o cenário de produção com `limit_merge_days`, ADR-0018).
- Teste que varre a tabela inteira leva a tag `full_scan` (fica fora da execução de 15 min).
- Diferença de dialeto DuckDB × BigQuery vira macro com `adapter.dispatch` (ADR-0013); `python scripts/validar_bigquery.py` (com `requirements-bigquery.txt`) precisa passar.
- Decisão nova ou mudança de rumo: crie um ADR a partir de `docs/adr/0000-template.md`, com alternativas descartadas, critério de sucesso e plano de execução. Marque suposições com ⚠️.
- Documentação em português.
