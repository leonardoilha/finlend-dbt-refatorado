# ADR-0006: Incremental com janela em `_ingested_at` e agregações idempotentes

- **Status:** Aceita
- **Data:** 2026-12-07
- **Etapa do desafio:** Parte 4
- **Decisores:** Leonardo

## Contexto

O produto quer a receita do dia a cada 15 minutos, e reconstruir a tabela inteira não é viável
em custo. O lote 2 traz transações novas (328), mudanças de status em transações antigas (22),
linhas atrasadas com `created_at` de dias antes (63 linhas) e repasses de transações que já
existiam (88). Invariante: lote 1 → incremental com lote 2 deve ser **idêntico** ao full
refresh dos dois lotes.

## Decisão

- `fct_transactions` é `incremental`, `unique_key = transaction_id`, estratégia `delete+insert`
  no DuckDB e `merge` no BigQuery, `on_schema_change = fail`.
- **Janela em `_ingested_at`** (quando chegou), não em `created_at` (quando aconteceu):
  eventos com `_ingested_at > max(_last_ingested_at) − 3h`, mais as transações que ganharam
  repasse novo pela marca d'água própria de repasses.
- O estado salvo das transações afetadas é lido de `{{ this }}` e combinado com os eventos
  novos usando as **mesmas** agregações associativas e idempotentes do full refresh
  ([ADR-0003](0003-grao-e-status-atual-por-updated-at.md)). Por construção, incremental ==
  full refresh.
- O nome do merchant **não** é desnormalizado no fato (ficaria congelado e quebraria a invariante).
- A margem de 3 horas é uma `var` (`incremental_lookback_hours`).

## Alternativas consideradas

| Alternativa | Por que foi descartada |
|---|---|
| Janela de N dias em `created_at` | Medido no lote 2: 3 dias perderiam 29 transações; 7 dias, 10. Atraso de negócio não tem limite |
| `append` + dedup na leitura | Joga o dedup para cada consulta (e para o agente); a tabela cresce com versões |
| `insert_overwrite` por partição de `created_date` | Uma mudança de status de 3 meses atrás reescreveria a partição inteira; e ainda precisa saber quais partições tocar |
| Snapshot dbt | Pensado para dimensões lentas; 96 execuções por dia com histórico completo é caro e não é o que foi pedido |
| Microbatch do dbt (`event_time`) | Recorta por tempo do evento, o que volta ao problema das linhas atrasadas; o estado de uma transação atravessa vários lotes |
| `trade_name` no fato | 1.141 linhas divergiriam do full refresh após a troca de nome de 3 merchants |

## Consequências

- **Positivas:** invariante provada; reentregas e sobreposição de janela são inofensivas;
  linha atrasada no negócio entra normalmente.
- **Negativas:** uma linha cujo `_ingested_at` seja **anterior** à marca d'água − 3h (backfill
  que grava o horário original, commit do ingestor com mais de 3h de atraso) fica fora até o
  próximo full refresh. Mitigado pelo teste de status recalculado e pelo full refresh semanal
  ([ADR-0008](0008-orquestracao-e-slo-de-15-minutos.md)).

## Critério de sucesso

- `scripts/provar_invariante.py` termina com `INVARIANTE OK`: 0 linhas de diferença em
  `fct_transactions`, `fct_settlements`, `dim_merchants` e `merchant_summary`, e uma segunda
  execução sem dados novos não muda nada.
- Custo por execução proporcional ao volume novo, não ao histórico (estimativa no README:
  de ~8,6 TB/dia para dezenas de GB/dia num cenário de 1 milhão de transações/dia).

## Definition of done

- [x] Modelo incremental com as duas marcas d'água.
- [x] Script de prova que sai com código 1 se houver diferença.
- [x] Configs de partição e cluster para BigQuery condicionados ao adaptador.
- [x] Seção no README sobre BigQuery e sobre linha fora da janela.
- [ ] Prova da invariante rodando em CI ([ADR-0009](0009-ci-com-prova-da-invariante.md)).

## Plano de execução

1. [x] Perfilar o lote 2 por tipo de mudança.
2. [x] Medir janelas em `created_at` (3 e 7 dias) para justificar `_ingested_at`.
3. [x] Implementar e provar a invariante.
4. [ ] Em produção: `incremental_predicates` de 35 dias na execução de 15 min + execução diária sem limite ([ADR-0008](0008-orquestracao-e-slo-de-15-minutos.md)).

## Suposições

> ⚠️ **Suposição:** 3 horas cobrem os commits fora de ordem do ingestor. Nos lotes, o atraso de
> ingestão tem mediana de 16 min e p95 de 29 min; 3h é uma margem de ~6x o p95.
>
> ⚠️ **Suposição:** `_ingested_at` é monotônico por commit do ingestor (não é reescrito em
> reprocessamentos).

## Referências

- `models/marts/fct_transactions.sql`, `scripts/provar_invariante.py`, README Parte 4.
