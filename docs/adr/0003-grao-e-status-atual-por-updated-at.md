# ADR-0003: Fato com uma linha por transação e status atual por `updated_at`

- **Status:** Aceita
- **Data:** 2026-12-07
- **Etapa do desafio:** Parte 2 (problema 1 do diagnóstico)
- **Decisores:** Leonardo

## Contexto

`raw.transactions` é um log append-only: cada mudança de status é uma linha nova. O legado
"deduplica" com `row_number() ... order by settlement_date`, que não desempata nada. Medido no
lote 1, o mesmo dado dá R$ 612.319,35 ou R$ 530.568,51 de "receita" conforme a ordem física
das linhas (correto: R$ 571.443,93). Além disso, o ingestor reentrega eventos (156 reentregas
exatas) e entrega fora de ordem: em 212 transações a última linha que chegou não é o último
evento.

## Decisão

`fct_transactions` tem grão de **uma linha por transação** (sem as de teste). O status atual é
`arg_max(status, (updated_at, precedência))`, ou seja, o do evento mais recente pelo momento
em que aconteceu, com desempate determinístico pela precedência
`authorized < captured/failed < refunded < chargeback` (macro `status_rank`). O momento de
cada status vira coluna (`captured_at_*`, `refunded_at_*`...).

## Alternativas consideradas

| Alternativa | Por que foi descartada |
|---|---|
| `row_number() over (... order by _ingested_at desc)` (última linha que chegou) | Erra 212 transações do lote 1 (126 capturadas e 86 falhas ficariam como `authorized`) |
| Dedup no staging | Obrigaria o incremental a reler todo o histórico para reconstruir o estado, ou a deduplicar duas vezes. O staging fica 1:1 com a fonte e o fato consolida |
| Snapshot dbt (SCD 2) da transação | Guarda histórico que ninguém pediu, custa mais e não resolve a ordem fora de sequência |
| Tabela de eventos como fato principal | Correta, mas toda pergunta de negócio ("volume", "estornos") viraria um dedup no agente: alto risco de erro do LLM |

## Consequências

- **Positivas:** resultado determinístico; agregações associativas e idempotentes que
  sustentam o incremental ([ADR-0006](0006-incremental-por-ingested-at.md)).
- **Negativas:** o histórico completo de status só existe no staging (`stg_transactions__status_events`).
  Perguntas do tipo "quantas transações estavam capturadas em 01/10" não são respondidas pelo fato.

## Critério de sucesso

O teste singular `assert_current_status_follows_event_time` recalcula o status por outro
caminho (`row_number` sobre a fonte) e não encontra divergência, nem transação faltando ou
sobrando, em full refresh e depois de cargas incrementais.

## Definition of done

- [x] `fct_transactions` com `unique` + `not_null` em `transaction_id`.
- [x] Teste singular de status por tempo do evento.
- [x] Testes `not_before` (estorno e chargeback depois da captura).
- [x] Prova de não determinismo do legado (`scripts/demonstrar_nao_determinismo.py`).

## Plano de execução

1. [x] Perfilar versões por transação, reentregas e ordem de chegada × ordem do evento.
2. [x] Escrever a dobra com `min`/`max`/`arg_max`.
3. [x] Teste singular independente.
4. [ ] Confirmar com o time de produto a precedência em empates (hoje só ocorre em reentrega do mesmo status).

## Suposições

> ⚠️ **Suposição:** `updated_at` é confiável como relógio do evento (vem do adquirente, não do
> ingestor). Nos lotes não há dois status diferentes com o mesmo `updated_at`.

## Referências

- [`docs/diagnostico.md`](../diagnostico.md), item 1.
- `models/marts/fct_transactions.sql`, `tests/assert_current_status_follows_event_time.sql`.
