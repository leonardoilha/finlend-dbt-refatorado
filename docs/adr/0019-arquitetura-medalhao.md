# ADR-0019: Arquitetura medalhão: todo mart lê da intermediate

- **Status:** Aceita
- **Data:** 2026-12-07
- **Etapa do desafio:** Partes 2 e 4 (transversal)
- **Decisores:** Leonardo

## Contexto

Depois do [ADR-0015](0015-intermediate-utc-e-marts-em-brasilia.md), só `fct_transactions` lia
da intermediate. Os outros marts pulavam a camada:

| Mart | Lia de | Colunas `*_utc` expostas |
|---|---|---|
| `dim_merchants` | `stg_merchants` (staging) | `merchant_updated_at_utc` |
| `fct_settlements` | `stg_settlements` (staging) | `paid_at_utc` |
| `fct_transaction_status_history` | `stg_transactions__status_events` (staging), com a lógica do incremental dentro do mart | `valid_from_utc`, `valid_to_utc` |
| `rpt_reference_dates` | `raw.transactions` (source direto) | `as_of_utc` |

Ou seja, a regra "UTC na intermediate, Brasília nos marts" valia para um modelo e não para os
outros, e quem lê o DAG não tinha uma regra única para saber de onde vem cada mart. O ADR-0015
tinha deixado o histórico de status de fora ("fica para uma decisão própria se fizer falta").
Leonardo pediu para levar todos os marts para a intermediate, no padrão medalhão.

## Decisão

Adotar a arquitetura medalhão com as pastas que já existem:

| Camada | Pasta | Tag | Pode ler de | Conteúdo |
|---|---|---|---|---|
| Bronze | `models/staging` | `bronze` | sources (e bronze, só na ponte `stg_settlement_transactions`) | 1:1 com a fonte: renomeia, tipa, deduplica entregas; UTC |
| Prata | `models/intermediate` | `silver` | bronze e prata | Entidades limpas, regras que não dependem de fuso nem moeda, estado dos incrementais; UTC |
| Ouro | `models/marts` | `gold` | prata e ouro | Tradução para o negócio: `*_brt`, reais, flags; o que a camada semântica e os analistas leem |

Modelos novos na prata: `int_merchants`, `int_settlements`, `int_reference_clock` e
`int_transaction_status_history` (a lógica de intervalos do ADR-0012 mudou de lugar, sem mudar
de regra). `fct_transaction_status_history` virou uma tradução incremental da int, como
`fct_transactions`. Nenhum mart expõe mais coluna `*_utc`.

`merchant_summary` continua lendo dos marts (ouro → ouro): é um agregado dos fatos e refazer a
conta a partir da prata duplicaria as regras de receita e TPV.

A regra é verificada na CI por `scripts/checar_camadas.py`, que lê o `manifest.json` e falha se
um modelo ler de uma camada que não pode.

## Alternativas consideradas

| Alternativa | Por que foi descartada |
|---|---|
| Renomear as pastas para `bronze/`, `silver/`, `gold/` | Muda schemas no warehouse, seletores dos jobs, CI, docs e a pergunta do avaliador "cadê o staging?". As tags dão o mesmo seletor (`tag:gold`) sem quebrar nada |
| Manter como estava (só `fct_transactions` na int) | Duas regras no mesmo DAG; três marts ainda expunham UTC, que é o erro de dia que o ADR-0005 quis evitar |
| `int_*` de passagem como `ephemeral` | Não aparece no warehouse, então não dá para testar nem consultar a prata ao investigar um número; o custo de uma view é zero |
| `merchant_summary` a partir da prata | Repetiria a regra de receita (taxa no repasse) e de TPV em dois lugares |
| Mover a ponte `stg_settlement_transactions` para a prata | É um `unnest` da fonte deduplicada, ainda 1:1 com o que veio do ingestor; mudar o nome mexe em testes e docs sem ganho |

## Consequências

- **Positivas:** uma regra só para o DAG inteiro, verificada na CI; nenhum mart com UTC; a
  lógica dos dois incrementais de estado (transação e histórico) fica na prata, e os marts
  são funções puras da linha da int; a prata vira base para outros marts sem refazer limpeza.
- **Negativas / custos:** 4 modelos a mais (12 → 16) e 29 testes a mais no build; o histórico
  de status passa a ter dois incrementais em sequência (int e fato), cada um com sua marca
  d'água, e um teste de reconciliação a mais (`reconcile_fct_status_history_with_int`); quem
  consultava `valid_from_utc` ou `paid_at_utc` nos marts precisa ir à int.

## Critério de sucesso

- Valores dos marts idênticos ao modelo anterior nas colunas em comum (EXCEPT ALL nos dois
  sentidos = 0 linhas no lote 1, nos 6 marts) e UTC da int idêntico às colunas `*_utc` antigas.
- `scripts/checar_camadas.py` sem violações; `provar_invariante.py` OK com as 4 tabelas
  da prata e os 5 marts.
- `scripts/demonstrar_reconciliacao.py` e `scripts/validar_bigquery.py` OK; as 5 perguntas
  da camada semântica com os mesmos números (`mf validate-configs` sem erro).

## Definition of done

- [x] `int_merchants`, `int_settlements`, `int_reference_clock`, `int_transaction_status_history` com `.yml` e testes.
- [x] Marts leem só da prata (ou de outro mart) e não têm colunas `*_utc`.
- [x] Testes de intervalo e reconciliação com a fonte apontam para a int; reconciliação fato × int nova.
- [x] `reconciliar.py` e o job de correção fazem full refresh de `int_transaction_status_history+`.
- [x] Tags `bronze`/`silver`/`gold` e `checar_camadas.py` na CI.
- [x] README, roadmap e CLAUDE.md atualizados.

## Plano de execução

1. [x] Fotografar os marts do lote 1 antes da mudança.
2. [x] Criar os modelos da prata e apontar os marts para eles.
3. [x] Mover a lógica do histórico para a int e transformar o fato em tradução incremental.
4. [x] Comparar com a foto (EXCEPT ALL), rodar build, invariante, reconciliação, BigQuery e MetricFlow.
5. [x] Documentar e abrir o PR.

## Suposições

> ⚠️ **Suposição:** nenhum consumidor fora deste repositório lê `paid_at_utc`,
> `merchant_updated_at_utc`, `valid_from_utc`/`valid_to_utc` ou `as_of_utc` direto dos marts.
> Se ler, a coluna está na int com o mesmo nome.

## Referências

- [ADR-0015](0015-intermediate-utc-e-marts-em-brasilia.md) (amplia a regra para todos os marts) e
  [ADR-0012](0012-historico-de-status-com-valid-from-valid-to.md) (regra dos intervalos, sem mudança).
- `models/intermediate/`, `models/marts/fct_transaction_status_history.sql`,
  `scripts/checar_camadas.py`, `tests/reconciliation/reconcile_fct_status_history_with_int.sql`.
