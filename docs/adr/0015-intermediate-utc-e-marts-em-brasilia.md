# ADR-0015: Estado em UTC na intermediate, fato só com datas de Brasília

- **Status:** Aceita
- **Data:** 2026-12-07
- **Etapa do desafio:** Partes 2 e 4 (complementa o [ADR-0005](0005-datas-de-negocio-em-brasilia.md) e o [ADR-0006](0006-incremental-por-ingested-at.md))
- **Decisores:** Leonardo

## Contexto

O [ADR-0005](0005-datas-de-negocio-em-brasilia.md) decidiu ter cada tempo em dois sabores,
`*_utc` (fonte) e `*_brt` (negócio). No `fct_transactions` isso deu **40 colunas**: 7 `*_utc`,
8 `*_brt` e o resto atributos, valores e flags. A camada semântica só usa `*_brt`, mas um
consumidor que lê o fato direto (BI, SQL ad hoc, o agente fora do MetricFlow) vê os dois e pode
cortar o dia em UTC, que é justamente o erro que o ADR-0005 corrige (1.460 de 6.973 vendas
capturadas no dia errado no lote 1).

As colunas `*_utc` estavam no fato por um motivo técnico: o incremental relê o próprio estado
salvo (`existing_partials`, de `{{ this }}`) para dobrar com os eventos novos, e esse estado é
em UTC. Na discussão da decisão 3, Leonardo propôs levar o UTC para a camada intermediate e
deixar no fato só o Brasília.

## Decisão

1. **`int_transactions`** (nova camada `intermediate`, schema `intermediate`) passa a ser o modelo
   incremental com o estado da transação **em UTC**: a dobra dos eventos, o vínculo com o repasse
   (com bruto e taxa do repasse) e as colunas `_ingested_at`. 23 colunas. Não é exposta na
   camada semântica.
2. **`fct_transactions`** vira uma tradução **linha a linha** da int: datas `*_brt`, valores em
   reais, flags e taxa em risco. Nenhuma coluna `*_utc` de negócio. **34 colunas.** Também
   incremental (merge por `transaction_id`): regrava só as transações cuja linha na int mudou
   (`_last_ingested_at` ou `_settlement_ingested_at` acima da marca d'água, com o mesmo lookback).
3. As colunas `_` de controle do pipeline (`_first_ingested_at`, `_last_ingested_at`,
   `_settlement_ingested_at`) continuam no fato, em UTC, porque são a marca d'água dele.
4. Entra `last_status_changed_at_brt`, para não perder a informação que estava em
   `last_status_changed_at_utc`.

## Alternativas consideradas

| Alternativa | Por que foi descartada |
|---|---|
| Manter tudo no fato (como estava) | O consumidor fora da camada semântica continua vendo UTC e pode errar o dia |
| Fato só com UTC e conversão numa view `*_brt` | Inverte o problema: a tabela "oficial" fica no fuso errado e a partição do BigQuery não pode ser a data de Brasília |
| `fct_transactions` como `table` (rebuild) sobre a int | Simples no DuckDB, mas no BigQuery reescreve o fato inteiro a cada 15 min, que é o custo que a Parte 4 quer evitar |
| `fct_transactions` como view sobre a int | A view teria de converter fuso em cada consulta e não teria partição por `created_date_brt` |
| Levar também `fct_transaction_status_history` para a int | O UTC faz parte da chave do intervalo (`valid_from_utc`); fica para uma decisão própria se fizer falta |

## Consequências

- **Positivas:** o fato mostra só o fuso do negócio (40 → 34 colunas); a lógica do incremental
  fica num lugar só, separada da apresentação; a int serve de base para outros marts em UTC.
- **Negativas / custos:** uma tabela a mais (a int duplica o estado, ~8 mil linhas no lote 1);
  dois incrementais em sequência, cada um com a sua marca d'água; testes de ordem de eventos
  existem nas duas camadas (UTC na int, Brasília no fato).

## Critério de sucesso

- Valores do fato idênticos ao modelo anterior nas colunas em comum (EXCEPT ALL nos dois
  sentidos = 0 linhas no lote 1) e UTC da int idêntico às colunas `*_utc` antigas.
- `provar_invariante.py` OK incluindo `intermediate.int_transactions`.
- As 5 perguntas da camada semântica com os mesmos números.
- `validar_bigquery.py` sem problemas.

## Definition of done

- [x] `models/intermediate/int_transactions.sql` + `.yml` com testes (únicos, não nulos, ordem
  dos eventos em UTC).
- [x] `fct_transactions` lendo a int, sem `*_utc` de negócio, com testes de ordem em `*_brt`.
- [x] Medidas da camada semântica sem referência a `*_utc`.
- [x] Int incluída na prova da invariante.
- [x] README, mapa de decisões e índice de ADRs atualizados.

## Plano de execução

1. [x] Mover a dobra e o vínculo com repasse para `int_transactions`.
2. [x] Reescrever `fct_transactions` como tradução incremental da int.
3. [x] Ajustar YAML, camada semântica e prova da invariante.
4. [x] Comparar com o modelo anterior e rodar build, invariante, perguntas e validação BigQuery.

## Suposições

> ⚠️ **Suposição:** ninguém fora da camada semântica depende das colunas `*_utc` do fato. Se
> algum consumidor precisar, ele lê `int_transactions` (ou ganha um mart próprio).

> ⚠️ **Suposição:** o teste de ordem em Brasília equivale ao de UTC porque o fuso não tem horário
> de verão desde 2019. Com horário de verão, uma hora se repete na virada e a ordem em horário
> de parede pode inverter; por isso o mesmo teste também roda em UTC na int.

## Referências

- `models/intermediate/int_transactions.sql`, `models/marts/fct_transactions.sql`
- `scripts/provar_invariante.py`
- [ADR-0005](0005-datas-de-negocio-em-brasilia.md), [ADR-0006](0006-incremental-por-ingested-at.md)
