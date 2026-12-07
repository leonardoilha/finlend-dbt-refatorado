# ADR-0008: Orquestração em três cadências e SLO de 15 minutos em 95% das execuções

- **Status:** Substituída por [ADR-0018](0018-orquestracao-dbt-cloud-e-slo.md)
- **Data:** 2026-12-07
- **Etapa do desafio:** Parte 4 (produção) e Parte 6
- **Decisores:** Leonardo

## Contexto

"Receita do dia atualizada a cada 15 minutos" precisa virar um critério que dê para medir.
Sem isso, não existe definition of done para o near real time: não se sabe se uma execução de
20 minutos é falha ou normal. O incremental também tem dois pontos cegos que pedem execuções
mais amplas: mudança de status em transação antiga (partição antiga no BigQuery) e linha com
`_ingested_at` anterior à janela ([ADR-0006](0006-incremental-por-ingested-at.md)).

## Decisão

**SLO (critério de sucesso do near real time):**

| Indicador | Meta | Como medir |
|---|---|---|
| Duração da execução de 15 min (`dbt build -s fct_transactions+ fct_settlements+`) | ≤ 15 min em **95%** das execuções (janela móvel de 7 dias) | `run_results.json` → tempo total por execução |
| Defasagem do fato em relação ao raw | `max(_ingested_at)` do raw − `max(_last_ingested_at)` do fato ≤ 30 min em 95% das medições | consulta de monitoramento após cada execução |
| Execuções com teste `error` falhando | 0 | alerta no canal de dados |

O SLO é medido contra `_ingested_at`, não contra o horário da transação: o atraso do próprio
ingestor (mediana 16 min, p95 29 min nos lotes) está fora do controle do dbt e é informado ao
usuário pelo agente ("dados até HH:MM").

**Três cadências no mesmo DAG (dbt Cloud ou Airflow), com lock entre elas:**

1. **A cada 15 min:** `dbt source freshness` como gate (ingestor parado → alerta e não roda);
   depois `dbt build -s fct_transactions+ fct_settlements+` com `incremental_predicates`
   limitando o MERGE às partições dos últimos 35 dias. Retry 2x com backoff.
2. **Diária, 3h:** mesmo modelo incremental sem o limite de partições + todos os testes.
3. **Semanal, domingo de madrugada:** `--full-refresh` + `provar_invariante` como auditoria.

## Alternativas consideradas

| Alternativa | Por que foi descartada |
|---|---|
| Meta de 100% das execuções em 15 min | Inalcançável com picos de slot e retries; vira alerta que todos ignoram. 95% deixa ~5 execuções por dia de folga |
| SLO por horário da transação ("transação aparece em 15 min") | Mistura o atraso do ingestor (p95 29 min) com o do dbt; a meta já nasceria violada |
| Só a execução de 15 min, sem diária | Mudanças de status em transações com mais de 35 dias nunca entrariam com `incremental_predicates` |
| Full refresh diário | Custo proporcional ao histórico todo dia; o incremental sem limite faz o mesmo trabalho por construção |
| Streaming (Dataflow / BigQuery continuous queries) | Resolve latência de segundos, que ninguém pediu; muito mais caro de operar para um requisito de 15 min |

## Consequências

- **Positivas:** "pronto" passa a ser verificável; o alerta dispara por tendência (p95), não
  por uma execução lenta isolada.
- **Negativas:** exige guardar `run_results.json` de cada execução (ou usar a API do dbt Cloud)
  para calcular o p95. Mudança de status em transação com mais de 35 dias aparece com até 24h
  de atraso.

## Critério de sucesso

Após 7 dias em produção: p95 da duração ≤ 15 min, p95 da defasagem ≤ 30 min e nenhuma
execução semanal com diferença na prova da invariante.

## Definition of done

- [ ] DAG com as três cadências e lock compartilhado.
- [ ] `incremental_predicates` no `fct_transactions` condicionado a uma `var` (ligada só na execução de 15 min).
- [ ] Coleta da duração por execução e painel com p95.
- [ ] Alerta de freshness e de teste `error`.

## Plano de execução

1. [ ] Adicionar `var('limit_merge_days')` e `incremental_predicates` ao modelo.
2. [ ] Criar os jobs (dbt Cloud: 3 jobs com `--vars`; Airflow: 3 DAGs com pool de tamanho 1).
3. [ ] Persistir `run_results.json` e montar a consulta do p95.
4. [ ] Rodar uma semana em sombra antes de ligar alertas.

## Suposições

> ⚠️ **Suposição:** o valor de 95% vem de uma conversa sobre boas práticas de definição de
> pronto, não de um requisito da FinLend; precisa ser validado com o produto.
>
> ⚠️ **Suposição:** no DuckDB local a execução incremental do lote 2 levou ~4 s (com testes).
> Esse número não diz nada sobre o BigQuery; a meta de 15 min só será medida lá.

## Referências

- README, Parte 4 ("Como ficaria no BigQuery") e Parte 6 ("Orquestração").
