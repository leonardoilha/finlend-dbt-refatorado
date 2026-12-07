# ADR-0014: Taxa em risco e repasse de venda já estornada

- **Status:** Aceita
- **Data:** 2026-12-07
- **Etapa do desafio:** Parte 2 (complementa o [ADR-0004](0004-receita-de-taxas-no-grao-do-repasse.md)) e Parte 3
- **Decisores:** Leonardo

## Contexto

O [ADR-0004](0004-receita-de-taxas-no-grao-do-repasse.md) definiu a receita da FinLend como a
taxa retida nos repasses e deixou em aberto o que acontece com a taxa quando a venda é
estornada ou contestada. Discutindo isso com os dados do lote 1:

- 426 transações repassadas estão hoje `refunded` ou `chargeback`.
- **300** foram desfeitas **depois** da data do repasse (226 estornos, 74 chargebacks), com a
  taxa já retida.
- **115** foram desfeitas **antes** da data do repasse (104 estornos, 11 chargebacks) e foram
  repassadas assim mesmo, pelo valor cheio: **R$ 9.089,78**. 114 são crédito.
- 11 foram desfeitas no mesmo dia do repasse.

O prazo de repasse é exato por meio de pagamento: Pix e débito em D+1, boleto em D+2 e
crédito em **D+30**. No crédito, um estorno dentro dos 30 dias não impede o repasse. O bruto do
repasse inclui a venda desfeita em todos os 2.913 repasses conferíveis, e não há repasse
negativo ou de ajuste que compense depois (`líquido = bruto − taxa` em todos).

Exemplo: T005644 (crédito, 2x, M014, R$ 30,29) foi capturada em 07/10, estornada em 08/10 e
repassada no S002675 em 06/11, pago em 07/11.

Os dados não dizem se (1) a FinLend devolve a taxa no estorno, nem se (2) o repasse de venda já
desfeita é dinheiro pago a mais ou é compensado em outro sistema.

## Decisão

1. **A receita não muda:** continua sendo a taxa retida (`fee_revenue_brl`), sem desconto.
2. **Taxa em risco**, como estimativa separada: `fee_at_risk_brl` no `fct_transactions` =
   `amount_cents × (taxa do repasse ÷ bruto do repasse) ÷ 100`, só para venda repassada e
   desfeita antes ou depois da data do repasse; zero nos demais casos.
3. **Flags** `is_reversed_before_settlement` e `is_reversed_after_settlement`, comparando a data
   do estorno ou chargeback (Brasília) com a `settlement_date`. O mesmo dia fica fora das duas,
   porque `settlement_date` não tem hora.
4. **Aviso, não erro:** teste `warn_settlement_of_reversed_transactions` lista os repasses de
   venda já desfeita (115 no lote 1).
5. **Camada semântica:** métricas `fee_at_risk_brl`, `reversed_before_settlement_transactions`
   e `reversed_before_settlement_brl`, todas pela data do repasse (o mesmo tempo da receita).
6. **Perguntas ao financeiro**, com o tamanho do impacto: a taxa é devolvida no estorno
   (R$ 662,91 no lote 1, 6,6% da receita)? O repasse de venda já desfeita (R$ 9.089,78) é
   compensado em algum lugar?

## Alternativas consideradas

| Alternativa | Por que foi descartada |
|---|---|
| Descontar a taxa em risco da receita | Afirma uma regra (a FinLend devolve a taxa) que nenhum dado confirma. Se não devolve, derruba a receita em 6,6% sem motivo |
| Só registrar no README (estado anterior) | O número fica certo, mas o risco não é consultável: o CFO e o agente não conseguem perguntar "quanto pode ser devolvido" |
| Ratear a taxa por transação como coluna de receita | Reintroduz o fan-out do legado com outra cara; a taxa só existe no repasse. Aqui a parte proporcional é usada só como estimativa de exposição e o teste garante soma ≤ taxa do repasse |
| Teste de repasse de venda estornada com severidade `error` | Travaria a execução de 15 minutos por algo que o modelo não pode corrigir; o caso é de conciliação |
| Receita estimada para vendas capturadas e ainda não repassadas (434 no lote 1) | Criaria um segundo número de "receita" competindo com o oficial, o "os números nunca batem" do enunciado. O agente informa que a taxa só aparece quando o repasse sai |

## Consequências

- **Positivas:** a dúvida vira um número auditável; quando o financeiro responder, a receita
  líquida é `fee_revenue_brl − fee_at_risk_brl`, uma conta na camada semântica, sem mudar modelo.
  O financeiro pode listar os repasses de venda já desfeita pela flag.
- **Negativas:** `fee_at_risk_brl` é ponto flutuante e estimativa (a regra real de cobrança pode
  não ser proporcional ao valor). O `fct_transactions` passa a ler o bruto e a taxa do repasse.
  Quem tem o fato já construído precisa de `--full-refresh` (colunas novas e `on_schema_change = fail`).

## Critério de sucesso

Lote 1, verificado em 2026-12-07:

| Verificação | Resultado |
|---|---|
| Vendas desfeitas antes / depois do repasse | 115 / 300 |
| Taxa em risco total (antes + depois) | R$ 662,91 (R$ 240,87 + R$ 422,04) |
| Valor repassado de venda já desfeita | R$ 9.089,78 |
| Exemplo S000058 / T002775 | R$ 26,35 × (2,80 ÷ 268,77) = R$ 0,27 |
| Última semana (09 a 15/11) na camada semântica | receita R$ 537,80; taxa em risco R$ 66,27; 8 vendas desfeitas repassadas (R$ 1.771,65) |
| Colunas antigas de todos os marts | idênticas à versão anterior |
| Invariante incremental, 5 perguntas, validação BigQuery | OK, sem diferença, 0 problemas |

## Definition of done

- [x] Colunas no `fct_transactions` + YAML com descrição e `llm_hint`.
- [x] Testes: taxa em risco ≤ taxa do repasse; só em venda desfeita e flags exclusivas; aviso de
  repasse de venda já desfeita.
- [x] Métricas na camada semântica.
- [x] README, mapa de decisões e SEMANTIC_NOTES atualizados.
- [ ] Resposta do financeiro às duas perguntas (muda a receita líquida, não o modelo).

## Plano de execução

1. [x] Medir os casos antes, no mesmo dia e depois do repasse, e o prazo por meio de pagamento.
2. [x] Implementar colunas, testes e métricas.
3. [x] Validar contra a versão anterior, invariante, 5 perguntas e BigQuery.
4. [ ] Levar as duas perguntas ao financeiro com os valores acima.
5. [ ] Se a taxa for devolvida: métrica derivada `net_fee_revenue_brl = fee_revenue_brl − fee_at_risk_brl`.

## Suposições

> ⚠️ **Suposição:** a taxa do repasse é proporcional ao valor das vendas. Se a FinLend cobra
> tarifa fixa por transação, a divisão real seria outra.
>
> ⚠️ **Suposição:** hoje a taxa não é devolvida no estorno (receita oficial sem desconto).
>
> ⚠️ **Suposição:** estorno no mesmo dia do repasse não entra em nenhum dos dois grupos.

## Referências

- `models/marts/fct_transactions.sql`, `tests/assert_fee_at_risk_*.sql`,
  `tests/warn_settlement_of_reversed_transactions.sql`, `semantic/metrics.yml`.
