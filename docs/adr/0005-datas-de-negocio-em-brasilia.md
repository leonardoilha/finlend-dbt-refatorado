# ADR-0005: Datas de negócio em America/Sao_Paulo e relógio oficial

- **Status:** Aceita
- **Data:** 2026-12-07
- **Etapa do desafio:** Parte 2 (problema 3) e Parte 3 (perguntas relativas)
- **Decisores:** Leonardo

## Contexto

Os timestamps raw estão em UTC e a FinLend opera em Brasília. O legado usa `date(created_at)`:
1.460 das 6.973 transações capturadas do lote 1 (20,9%) caem no dia errado. Para o produto de
"receita do dia a cada 15 minutos", o dia começaria às 21h. As perguntas da Parte 3 também usam
"hoje", "última semana", "último mês" e "este trimestre", e o enunciado define "agora" como o
maior `_ingested_at` de `raw.transactions`.

## Decisão

1. A conversão acontece **no dbt**, por macro com `adapter.dispatch` (`to_business_tz` e
   `to_business_date`): DuckDB usa `at time zone`, BigQuery usa `datetime(ts, tz)`.
2. Toda coluna de tempo existe em dois sabores: `*_utc` (fonte) e `*_brt` (negócio). A camada
   semântica expõe só `*_brt`; o agente nunca vê UTC.
3. O fuso é uma `var` (`business_timezone`), não um literal espalhado.
4. `rpt_reference_dates` materializa o "agora" e os limites de semana, mês e trimestre já em
   Brasília. É o passo 0 do agente.

## Alternativas consideradas

| Alternativa | Por que foi descartada |
|---|---|
| Deixar em UTC e converter no BI ou no agente | Cada consumidor converteria de um jeito; o LLM erraria o corte do dia |
| Offset fixo `- interval 3 hour` | Funciona hoje (sem horário de verão desde 2019), mas quebra se a regra mudar e não documenta a intenção |
| Converter no staging | O incremental e os testes comparam com a fonte em UTC; manter UTC até o mart facilita conferir |
| `current_date` como "hoje" | Contradiz o enunciado e torna as respostas não reproduzíveis |

## Consequências

- **Positivas:** "hoje" do agente = dia de Brasília, reproduzível a partir dos dados.
- **Negativas:** colunas duplicadas (`_utc`/`_brt`) aumentam a largura do fato.

## Critério de sucesso

O total por dia em Brasília confere com uma consulta independente sobre o raw (feito para as 5
perguntas, ver `SEMANTIC_NOTES.md`), e o relógio devolve 20/11/2026 11:49 no lote 1.

## Definition of done

- [x] Macros com dispatch DuckDB/BigQuery.
- [x] Colunas `*_brt` no fato de transações e de repasses.
- [x] `rpt_reference_dates` + entidade `reference_dates` na camada semântica.

## Plano de execução

1. [x] Medir o erro de dia do legado.
2. [x] Macros e colunas `*_brt`.
3. [x] Relógio oficial e passo 0 do agente.

## Suposições

> ⚠️ **Suposição:** "última semana" é a semana completa anterior, de segunda a domingo; "último
> mês" é o mês-calendário anterior; "este trimestre" vai do início do trimestre até hoje. O
> agente informa a leitura usada.

## Referências

- `macros/timezone.sql`, `models/marts/rpt_reference_dates.sql`.
