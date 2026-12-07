# ADR-0012: Histórico de status da transação com valid_from e valid_to

- **Status:** Aceita
- **Data:** 2026-12-07
- **Etapa do desafio:** Parte 2 (complementa o [ADR-0003](0003-grao-e-status-atual-por-updated-at.md)) e Parte 4
- **Decisores:** Leonardo

## Contexto

O [ADR-0003](0003-grao-e-status-atual-por-updated-at.md) deixou o fato com o estado atual, e
o preço registrado foi não responder "qual era o status da transação em 01/10". Esse
histórico só existia no staging, como log de entregas com reentregas, que não serve para
consulta. Na discussão do ADR-0003, Leonardo pediu um fato histórico com janela temporal
(`valid_from` e `valid_to`).

Números do lote 1: 16.110 linhas no raw, 156 reentregas exatas e 153 eventos que chegam
**depois** de um evento posterior da mesma transação (fora de ordem).

## Decisão

Novo modelo `fct_transaction_status_history`:

- **Grão:** uma linha por (`transaction_id`, `status`, `valid_from_utc`); reentregas viram uma
  linha só; sem transações de teste.
- **`valid_from`** = `updated_at` do evento. **`valid_to`** = `updated_at` do evento seguinte
  na ordem (`updated_at`, precedência do status), via `lead()`. Linha atual: `valid_to` nulo e
  `is_current = true`.
- **Intervalo meio aberto** `[valid_from, valid_to)`.
- Colunas `_utc` e `_brt`, como no resto do projeto.
- **Incremental:** mesma marca d'água em `_ingested_at` do `fct_transactions`. Para cada
  transação com evento novo, todas as linhas dela são recalculadas (eventos salvos em
  `{{ this }}` + eventos novos, deduplicados, `lead()` refeito). Chave do merge:
  (`transaction_id`, `status`, `valid_from_utc`). Como eventos nunca somem, o merge só atualiza
  `valid_to` de linhas existentes e insere as novas.

## Alternativas consideradas

| Alternativa | Por que foi descartada |
|---|---|
| Snapshot do dbt (SCD 2) | Grava quando o dbt viu a mudança (horário de ingestão), não quando aconteceu. Com execuções a cada 15 min, duas mudanças na mesma janela viram uma. A reentrega da T000436 faria a transação voltar a "autorizada" |
| Fechar só a última linha aberta quando chega evento novo | Funciona para os 22 casos do lote 2, mas falha com os 153 eventos fora de ordem do lote 1, que entram no meio e mudam o `valid_to` da linha anterior |
| `valid_to = 9999-12-31` na linha atual | Simplifica o `between`, mas esconde que a linha está aberta. Nulo + `is_current` é explícito e é o padrão das dimensões SCD 2 do MetricFlow |
| Intervalo fechado `[valid_from, valid_to]` | O instante da mudança cairia em duas linhas e contaria a transação duas vezes |
| Usar o staging de eventos direto | Tem reentregas e não tem `valid_to`; toda consulta repetiria o dedup e o `lead()` |

## Consequências

- **Positivas:** responde status em um instante e duração em cada status (mediana: 2h46
  autorizada; 9 dias e 18h de captura até estorno ou chargeback). A invariante continua valendo.
- **Negativas:** mais um modelo incremental para manter. No BigQuery, recalcular uma transação
  antiga lê as linhas dela em `{{ this }}`; o cluster por `transaction_id` limita esse custo.

## Critério de sucesso

- Status em 01/10/2026 00:00 (Brasília), lote 1: 4.596 captured, 380 failed, 244 refunded,
  169 authorized e 54 chargeback, igual à conta feita direto no raw.
- `provar_invariante.py`: 16.332 linhas nos dois cenários, 0 diferença.
- Os 4 testes singulares passam e falham quando um intervalo é corrompido (verificado
  reabrindo a linha `captured` da T001014: 3 testes falharam).

## Definition of done

- [x] Modelo incremental + YAML com grão, `meta` e testes genéricos.
- [x] Testes singulares: `valid_to > valid_from`; uma linha atual por transação; sem
  sobreposição nem buraco; status atual igual ao `current_status` de `fct_transactions`.
- [x] Tabela incluída na prova da invariante.
- [ ] Expor na camada semântica (próximo passo, se o agente precisar de perguntas históricas).

## Plano de execução

1. [x] Medir reentregas, eventos fora de ordem e mudanças do lote 2.
2. [x] Implementar o modelo e os testes.
3. [x] `dbt build` no lote 1 e `provar_invariante.py`.
4. [x] Teste negativo: corromper um intervalo e ver os testes falharem.
5. [ ] Semantic model `transaction_status_history` com `validity_params` (SCD 2 do MetricFlow).

## Suposições

> ⚠️ **Suposição:** `updated_at` é o relógio do evento (mesma suposição do ADR-0003).
>
> ⚠️ **Suposição:** eventos nunca são apagados do raw. Se forem, o merge deixaria uma linha
> órfã até o full refresh semanal.

## Referências

- `models/marts/fct_transaction_status_history.sql`, `tests/assert_status_history_*.sql`.
