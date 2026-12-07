# ADR-0002: Adotar o estilo de código do academy-dbt

- **Status:** Aceita (formatação e estrutura). Prefixos de coluna: ver [ADR-0011](0011-prefixos-de-coluna.md)
- **Data:** 2026-12-07
- **Etapa do desafio:** transversal (Partes 2, 3 e 4)
- **Decisores:** Leonardo

## Contexto

A primeira versão do projeto tinha estilos misturados: vírgulas à direita, aliases curtos
(`c.`, `sl.`, `s`), CTEs sem padrão de nome, um `_marts.yml` com todos os modelos e testes em
lista inline (`tests: [unique, not_null]`). Funcionava, mas a leitura e o diff de PR ficavam
piores. Leonardo já tem um padrão próprio, usado no projeto
[academy-dbt](https://github.com/leonardoilha-indicium/academy-dbt) (guia de estilo SQL e dbt
da Indicium).

## Decisão

Seguir o academy-dbt em todo código novo e no código refatorado:

| Regra | Como fica |
|---|---|
| CTEs | `with` sozinho na linha; cada CTE indentada com 4 espaços; a partir da segunda, `, nome as (` |
| Importação | Uma CTE por `ref`/`source` no topo (`source`, `settlements`, `transactions`...) com `select *` |
| Vírgulas | À esquerda, inclusive em `config()` |
| Fechamento | Última CTE chamada `final` (ou `renamed` no staging) e o modelo termina em `select *\nfrom final` |
| Joins | Sem aliases curtos: qualifica com o nome da CTE; `on` na linha de baixo, indentado |
| Palavras-chave | Minúsculas |
| YAML | Um `.yml` por modelo, ao lado do `.sql`; fontes em `models/staging/raw/raw.yml` |
| Testes | `data_tests:` (chave atual do dbt) em lista de blocos, linha em branco entre colunas |
| Documentação | Toda coluna testada tem `description`; grão declarado na descrição do modelo |
| `dbt_project.yml` | Comentário explicando cada camada |

Fica **fora** de propósito:

- `models/legacy/` e `legacy/`: são a cópia do código herdado, usada como evidência do
  diagnóstico. Reformatar mudaria a evidência.
- Descrições em inglês (o academy-dbt usa inglês): aqui ficam em **português**, porque o
  enunciado, o time e o agente de IA da FinLend trabalham em português, e as descrições são
  lidas pelo LLM.
- Prefixos de tipo nas colunas (`vl_`, `nk_`, `dt_`, `sk_`...): decisão separada, ver
  [ADR-0011](0011-prefixos-de-coluna.md).

## Alternativas consideradas

| Alternativa | Por que foi descartada |
|---|---|
| Manter o estilo misto | Diff ruim e leitura inconsistente. O enunciado avisa que "copiar e colar sem revisar será perceptível" |
| Guia da dbt Labs (vírgula à direita, `_models.yml` por pasta) | Válido, mas não é o padrão que o Leonardo já pratica e defende |
| SQLFluff com regras automáticas | Bom para CI, mas o dialeto DuckDB + Jinja do incremental gera falsos positivos e configurar levaria mais tempo do que o ganho no desafio. Fica como próximo passo no [ADR-0009](0009-ci-com-prova-da-invariante.md) |

## Consequências

- **Positivas:** cada modelo lê de cima para baixo (importa → transforma → `final`);
  diffs menores; YAML por modelo deixa claro onde mexer.
- **Negativas:** mais arquivos (um `.yml` por modelo). O `fct_transactions` ganhou a CTE
  `watermarks` também no full refresh (com 1900-01-01), para não começar o `with` com um bloco
  condicional.

## Critério de sucesso

Refatoração **sem mudança de resultado**: todas as tabelas de marts e staging idênticas, linha
a linha, às da versão anterior; invariante da Parte 4 continua OK; resultados das 5 perguntas
iguais.

Resultado medido em 2026-12-07 (lote 1 + lote 2, `EXCEPT ALL` nos dois sentidos contra o build
da `main`): `fct_transactions`, `fct_settlements`, `dim_merchants`, `merchant_summary`,
`rpt_reference_dates`, `stg_settlement_transactions` e `stg_transactions__status_events` com
0 linhas de diferença e as mesmas colunas, na mesma ordem. `provar_invariante.py`: OK.
`dbt build` no lote 1: 77 ok + 1 aviso intencional.

## Definition of done

- [x] Staging, marts, utils, testes singulares, testes genéricos e macros no novo estilo.
- [x] Um `.yml` por modelo; `_marts.yml`, `_staging.yml`, `_utils.yml` e `sources.yml` removidos.
- [x] `tests:` → `data_tests:` nos YAMLs e no `dbt_project.yml`.
- [x] Comparação linha a linha com a versão anterior sem diferença.
- [x] Invariante incremental OK.

## Plano de execução

1. [x] Ler o academy-dbt e extrair as regras (tabela acima).
2. [x] Guardar um banco de referência gerado pela `main`.
3. [x] Reescrever staging → marts → testes → macros.
4. [x] Dividir os YAMLs e completar descrições faltantes.
5. [x] `dbt build`, comparação com a referência, `provar_invariante.py` e as 5 perguntas.

## Suposições

> ⚠️ **Suposição:** o guia da Indicium referenciado no README do academy-dbt é o mesmo padrão
> que aparece nos modelos daquele repositório; as regras acima foram extraídas dos modelos,
> não de um documento de guia.

## Referências

- [academy-dbt](https://github.com/leonardoilha-indicium/academy-dbt), por exemplo
  `models/staging/sales/stg_sales_order_header.sql` e `models/marts/sales/fact_sales.sql`.
