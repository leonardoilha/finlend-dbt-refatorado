# ADR-0004: Receita da FinLend = taxas, no grão do repasse

- **Status:** Aceita
- **Data:** 2026-12-07
- **Etapa do desafio:** Parte 2 (problemas 2 e 4 do diagnóstico) e Parte 3 (pergunta 3)
- **Decisores:** Leonardo

## Contexto

`fee_amount_cents` é a taxa do **repasse inteiro**. O legado junta transação × repasse e copia
a taxa para cada transação coberta: 1.947 repasses cobrem mais de uma transação (até 8), e o
`merchant_summary` mostra R$ 29.534,43 de taxas contra R$ 10.069,83 reais (2,93 vezes). O
legado também chama de "receita" o `revenue_impact`, que é volume do merchant (TPV), não
dinheiro da FinLend.

## Decisão

1. A receita da FinLend é a **soma de `fee_amount` dos repasses**, reconhecida na
   `settlement_date`, pago ou não (`is_paid` permite filtrar).
2. `fct_settlements` (uma linha por repasse) é a **única fonte** de taxas. Não existe medida de
   taxa por transação.
3. A ligação transação → repasse fica numa ponte (`stg_settlement_transactions`, uma linha por
   par) com join por igualdade; o fato de transações leva só o `settlement_id`.
4. O antigo `revenue_impact` vira `net_tpv` (volume líquido do merchant), com `llm_hint`
   dizendo que não é receita.

## Alternativas consideradas

| Alternativa | Por que foi descartada |
|---|---|
| Ratear a taxa do repasse entre as transações (proporcional ao valor) | Inventa um número que a fonte não tem; arredondamento de centavos não fecha com o repasse |
| Manter `join ... in unnest()` e corrigir só com `distinct` | Continua sendo cross join filtrado no BigQuery (custo quadrático) e o `distinct` em valores é frágil (dois repasses com a mesma taxa somem) |
| Reconhecer a taxa em `paid_at` | `paid_at` é quando o merchant recebe; a taxa é retida no repasse. Também deixaria a receita de repasses agendados de fora |
| Chamar TPV de receita (como o legado) | O enunciado diz que a taxa é "retida pela FinLend"; TPV é dinheiro do merchant |

## Consequências

- **Positivas:** receita bate com a fonte; joins semânticos sempre fato → dimensão, sem fan-out.
- **Negativas:** não dá para responder "receita por meio de pagamento" nem "receita do dia" em
  tempo real (taxa só existe quando o repasse é gerado). Registrado no SEMANTIC_NOTES.

## Critério de sucesso

`assert_fees_not_fanned_out`: soma de taxas igual na fonte deduplicada, no fato e no resumo por
merchant. `assert_settlement_amounts_balance`: bruto − taxa = líquido em todo repasse.

## Definition of done

- [x] `fct_settlements` + ponte + testes singulares.
- [x] Métrica `fee_revenue_brl` na camada semântica sobre `settlement_date`.
- [x] `llm_hint` em `net_amount_cents` avisando que não é receita.

## Plano de execução

1. [x] Medir o fan-out do legado por merchant.
2. [x] Criar a ponte e o fato de repasses.
3. [x] Testes de conciliação.
4. [ ] Validar com o financeiro: reconhecimento na `settlement_date` e devolução de taxa em estorno após repasse.

## Suposições

> ⚠️ **Suposição:** a taxa é reconhecida na `settlement_date`, não no pagamento.
>
> ⚠️ **Suposição:** `settlement_date` já é data de negócio em Brasília (é `DATE`, não `TIMESTAMP`).
>
> ⚠️ **Suposição:** estorno depois do repasse não devolve taxa (não há dado para decidir).

## Referências

- [`docs/diagnostico.md`](../diagnostico.md), itens 2 e 4.
- `models/marts/fct_settlements.sql`, `models/staging/raw/stg_settlement_transactions.sql`,
  `tests/assert_fees_not_fanned_out.sql`.
