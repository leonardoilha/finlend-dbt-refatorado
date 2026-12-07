# ADR-0016: Reconciliação diária do incremental com full refresh condicional

- **Status:** Aceita
- **Data:** 2026-12-07
- **Etapa do desafio:** Partes 4 e 6 (complementa o [ADR-0006](0006-incremental-por-ingested-at.md) e substitui o full refresh semanal proposto no [ADR-0008](0008-orquestracao-e-slo-de-15-minutos.md))
- **Decisores:** Leonardo

## Contexto

O incremental lê eventos com `_ingested_at` acima da marca d'água menos 3 horas
([ADR-0006](0006-incremental-por-ingested-at.md)). Uma linha que chegue com `_ingested_at`
mais antigo que isso (backfill que grava o horário original, commit do ingestor com mais de
3h de atraso) fica fora do estado salvo. A proteção prevista era um full refresh semanal às
cegas: caro quando não há nada errado e lento quando há (até 7 dias com o número errado).

Na discussão da decisão 4, Leonardo propôs um teste que encontre as transações perdidas e
dispare o full refresh só quando acusar, e depois perguntou pelo custo de rodá-lo todo dia.

**Correção de número do ADR-0006.** O ADR-0006 diz que janelas de 3 e 7 dias em `created_at`
perderiam 29 e 10 transações do lote 2. Recalculado (transações do lote 2 com
`_ingested_at − created_at` acima de N dias): **1 dia = 53, 3 dias = 43, 7 dias = 12**. A
conclusão (janela em `_ingested_at`) não muda. ADR aceito não se edita; a correção fica aqui.

## Decisão

1. Dois testes de **reconciliação** (`tests/reconciliation/`, tag `reconciliation`,
   severidade `warn`) recalculam o estado direto do staging, sem marca d'água, e comparam com
   o que os incrementais salvaram:
   - `reconcile_int_transactions_with_source`: status atual, momentos de cada status,
     `_last_ingested_at` e repasse de cada transação em `int_transactions`. Implementação
     independente do modelo (`row_number` em vez de `arg_max`).
   - `reconcile_status_history_with_source`: todo evento distinto (transação, status,
     `updated_at`) tem intervalo em `fct_transaction_status_history`, e vice-versa.
2. `scripts/reconciliar.py` roda só esses testes. Se algum devolver linhas, faz
   `dbt build --full-refresh` **apenas da cadeia afetada** (`int_transactions+` e/ou
   `fct_transaction_status_history+`) e roda os testes de novo para confirmar que zerou.
3. **Cadência diária**, de madrugada, no job diário do [ADR-0008](0008-orquestracao-e-slo-de-15-minutos.md),
   com o mesmo lock da execução de 15 min. Ela substitui o full refresh semanal às cegas.
4. A execução de 15 min exclui a tag (`--exclude tag:reconciliation`), porque os testes varrem a
   fonte inteira. No `dbt build` local e na CI eles rodam (são baratos no lote e reforçam a
   prova da invariante).

## Alternativas consideradas

| Alternativa | Por que foi descartada |
|---|---|
| Full refresh semanal às cegas (ADR-0008) | Paga o rebuild toda semana mesmo sem erro; um dado perdido fica até 7 dias errado |
| Full refresh diário às cegas | ~US$ 30/mês no cenário do README ⚠️ e trava a execução de 15 min durante o rebuild |
| Reconciliação semanal | Mesma lógica, mas até 7 dias com número errado para economizar ~US$ 10/mês ⚠️ |
| Aumentar o lookback (ex.: 24h) | Lê 8x mais a cada 15 min e ainda não cobre backfill com horário original de dias atrás |
| Teste com severidade `error` | Pararia o pipeline; o certo é corrigir automaticamente e alertar só se a correção falhar |
| Só o teste de status já existente | Ele só vê status; não pega momento de evento, repasse ou o histórico |

## Consequências

- **Positivas:** dado perdido corrigido em no máximo 24h; full refresh só quando necessário e só
  na cadeia afetada; a reconciliação vira um sinal de saúde do ingestor (divergência ≠ 0 diz
  que houve backfill ou atraso fora da margem).
- **Negativas / custos:** a reconciliação varre a fonte inteira todo dia e cresce com o
  histórico (dobra com 12 meses). Estimativa no cenário do README (1 milhão de transações por
  dia, 6 meses, US$ 6,25/TiB on-demand) ⚠️: **~66 GB por execução, ~US$ 0,40, ~US$ 12/mês**;
  full refresh da cadeia, quando acusar, ~US$ 0,60 a 1,00 por vez.

## Critério de sucesso

- `python scripts/demonstrar_reconciliacao.py`: um estorno injetado com `_ingested_at` 5h antes
  da marca d'água fica fora do incremental, os dois testes acusam 1 divergência cada, o full
  refresh da cadeia corrige e a reconciliação final dá 0 (verificado: T000001 vai de
  `captured` para `refunded`, 24 s no total).
- Nos lotes 1 e 2 sem injeção, os testes devolvem 0 linhas (o `dbt build` e a prova da
  invariante passam).

## Definition of done

- [x] Dois testes com a tag `reconciliation`.
- [x] `scripts/reconciliar.py` com `--so-testar`.
- [x] `scripts/demonstrar_reconciliacao.py` e passo na CI.
- [x] README (Parte 4 e orquestração) e mapa de decisões atualizados.
- [ ] Em produção: job diário no orquestrador e alerta quando a correção não zerar.

## Plano de execução

1. [x] Testes de reconciliação independentes do modelo.
2. [x] Script de correção pela cadeia afetada.
3. [x] Demonstração com linha perdida de propósito.
4. [ ] Em produção: agendar no job diário, com lock e alerta.
5. [ ] Se o custo crescer: checar antes os metadados de partição do raw
   (`INFORMATION_SCHEMA.PARTITIONS`, partição antiga modificada recentemente = backfill) e só
   então rodar a reconciliação completa.

## Suposições

> ⚠️ **Suposição:** os números de custo são estimativa sobre um cenário ilustrativo (1 milhão de
> transações por dia, ~2 eventos por transação, 6 meses de histórico, colunas lidas sem o JSON
> de metadata). Medir os bytes reais no primeiro mês em produção.
>
> ⚠️ **Suposição:** 1 a 3 minutos de execução por reconciliação no BigQuery nesse cenário; não
> medido.

## Referências

- `tests/reconciliation/`, `scripts/reconciliar.py`, `scripts/demonstrar_reconciliacao.py`
- [ADR-0006](0006-incremental-por-ingested-at.md), [ADR-0008](0008-orquestracao-e-slo-de-15-minutos.md)
