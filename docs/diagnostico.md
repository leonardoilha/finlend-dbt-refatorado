# Parte 1 — Diagnóstico do projeto legado

Todos os números abaixo foram medidos sobre o **lote 1** (16.110 linhas de eventos, 7.998
transações, 2.929 repasses). As consultas estão em
[`analyses/diagnostico_lote1.sql`](../analyses/diagnostico_lote1.sql) e rodam contra uma cópia
do legado adaptada ao DuckDB (`models/legacy/`, desligada por padrão; ver
[`legacy/README.md`](../legacy/README.md)).

Ordem: do que mais distorce número de negócio para o que é higiene. Os três primeiros são os
que corrigi na Parte 2.

| # | Problema | Gravidade | Corrigido em código? |
|---|----------|-----------|----------------------|
| 1 | Grão errado: o relatório escolhe ao acaso uma das versões de status da transação | Crítica | Sim |
| 2 | Taxa do repasse repetida em cada transação (fan-out) | Crítica | Sim |
| 3 | Datas em UTC em vez do horário de Brasília | Alta | Sim |
| 4 | "Receita" mal definida (volume com sinal, estorno contado em dobro) | Alta | Sim (junto com o 1) |
| 5 | Taxa de chargeback sem definição (denominador e período) | Alta | Sim |
| 6 | Custo: rebuild total + join `IN UNNEST` sem chave + views sobre raw | Alta (custo) | Parcial (Parte 4 e 6) |
| 7 | `CURRENT_TIMESTAMP()` como `loaded_at`: resultado muda a cada execução | Média | Sim |
| 8 | Merchants lidos direto da fonte e agrupados por nome mutável | Média | Sim |
| 9 | Repasses órfãos, não pagos e de transações estornadas sem tratamento | Média | Parcial (testes + flags) |
| 10 | Dinheiro em FLOAT | Baixa | Sim |
| 11 | Sem testes, documentação, freshness ou grão declarado | Média (confiabilidade) | Sim |
| 12 | `partition_by` no formato BigQuery quebra o dbt-duckdb atual | Baixa | Sim |

---

## 1. Grão errado: o relatório escolhe ao acaso uma versão de status (crítica)

**O que está errado.** `raw.transactions` é um log append-only: cada mudança de status vira
uma linha nova com o mesmo `transaction_id`. O `stg_transactions` não consolida nada, então
uma transação `authorized → captured → refunded` entra no `revenue_report` com duas linhas
(`captured` e `refunded`; a `authorized` cai no filtro). O "dedup" é:

```sql
ROW_NUMBER() OVER (PARTITION BY transaction_id ORDER BY settlement_date DESC) ... QUALIFY rn = 1
```

`settlement_date` é igual em todas as versões da mesma transação, então o `ORDER BY` não
desempata nada: a linha que sobra é qualquer uma. No BigQuery isso é não determinístico de
verdade (depende de como os slots leem os dados).

**Prova nos dados.** Rodei o legado duas vezes sobre o mesmo lote 1, mudando só a ordem
física das linhas (`scripts/demonstrar_nao_determinismo.py`):

| Execução | "Receita" total | Chargebacks no relatório |
|---|---|---|
| Ordem original | R$ 612.319,35 | 0 |
| Linhas em outra ordem | R$ 530.568,51 | 85 |
| **Correto (TPV líquido)** | **R$ 571.443,93** | **85** |

Mesmos dados, R$ 81,7 mil de diferença entre execuções. Na primeira ordem, todas as 441
transações estornadas ou contestadas aparecem como `captured`. Isso explica por que "os
números nunca batem": eles mudam a cada rebuild.

**Armadilha na correção.** A correção óbvia, "pegar a última linha que chegou"
(`ORDER BY _ingested_at DESC`), também está errada: o ingestor reentrega eventos antigos
atrasados. 212 transações ficariam com status `authorized` quando na verdade foram
`captured` (126) ou `failed` (86). A ordem certa é a do evento (`updated_at`). Também há
156 reentregas exatas (mesmo status, mesmo `updated_at`).

**Impacto.** Receita, contagem de transações, estornos e chargebacks errados e instáveis.
Nenhum número do relatório é reprodutível.

**Correção.** Modelo fato com grão explícito de uma linha por transação
(`fct_transactions`). O status atual é `arg_max(status, updated_at)`, com desempate por
precedência do status. Os momentos de cada status viram colunas (`captured_at`,
`refunded_at`...). Um teste singular recalcula o status por outro caminho e compara.

## 2. Taxa do repasse repetida em cada transação (crítica)

**O que está errado.** `fee_amount_cents` é a taxa do **repasse inteiro**. O join
transação × repasse copia essa taxa para cada transação coberta, e o `merchant_summary`
soma tudo: `SUM(fee_amount)`. O mesmo vale para `net_amount`.

**Prova nos dados.** 1.947 repasses cobrem mais de uma transação (até 8).

| | Taxas totais |
|---|---|
| Legado (`merchant_summary.total_fees`) | R$ 29.534,43 |
| Real (soma de `raw.settlements`) | R$ 10.069,83 |

O legado mostra **2,93 vezes** a receita de taxas real. Por merchant, o erro vai de 2,4x a
3,4x (M012: R$ 1.646,98 contra R$ 487,45).

**Impacto.** É a receita da FinLend. Qualquer análise de rentabilidade por merchant, ou
reporte ao CFO, sai quase três vezes maior.

**Correção.** `fct_settlements` com grão de repasse é a única fonte de taxas. A ligação
transação → repasse fica numa ponte (`stg_settlement_transactions`) e o fato de transações
leva só o `settlement_id`. Não existe medida de taxa por transação. Teste singular
`assert_fees_not_fanned_out` compara fonte, fato e resumo.

## 3. Datas em UTC em vez do horário de Brasília (alta)

**O que está errado.** `DATE(t.created_at)` corta o dia em UTC. A FinLend opera em
Brasília (UTC−3): tudo que acontece entre 21h e meia-noite cai no dia seguinte.

**Prova nos dados.** 1.460 das 6.973 transações capturadas (**20,9%**) caem no dia errado.
Em 03/07/2026 o legado mostra 25 transações e o certo são 37. No mês, o legado
mostra 9 transações a menos em junho e 12 a mais em novembro.

**Impacto.** "Receita de hoje", fechamento mensal e trimestral e qualquer comparação com o
extrato do merchant ficam errados. Para o produto de "receita do dia a cada 15 minutos",
o dia começaria às 21h.

**Correção.** Macro `to_business_tz` (DuckDB: `AT TIME ZONE`; BigQuery:
`DATETIME(ts, 'America/Sao_Paulo')`). O UTC da fonte fica na camada intermediate; os marts
só têm colunas `*_brt` (negócio), e a partição é por `created_date_brt`
([ADR-0015](adr/0015-intermediate-utc-e-marts-em-brasilia.md)).

## 4. "Receita" mal definida (alta)

`revenue_impact` é `+amount` para captured e `-amount` para refunded e chargeback. Dois
problemas:

- Combinado com o problema 1, uma transação estornada aparece só com a linha de estorno:
  vale `-amount`, quando o certo seria zero (capturou e devolveu). O erro é de 2x o valor.
- O nome engana: isso é volume transacionado do merchant (TPV), não receita da FinLend. A
  receita da FinLend são as taxas (problema 2).

**Correção.** Medidas com nome explícito: `captured_tpv` (bruto), `net_tpv` (capturado
menos estornos e chargebacks pelo estado atual) e `fee_revenue` (taxas, em
`fct_settlements`). A camada semântica documenta que "faturamento da FinLend" = taxas.

## 5. Taxa de chargeback sem definição (alta)

`chargebacks / COUNT(*)` sobre o relatório. Por causa do problema 1, na execução padrão o
numerador é **zero para todos os merchants**, quando o certo é 85 chargebacks. Mesmo
corrigido, falta definir o denominador (todas as linhas? só capturadas?) e o período (data
da venda ou do chargeback?). M017, por exemplo, tem taxa real de 4,8% e o legado mostra 0%.

**Correção.** Denominador: transações capturadas no período (inclui as depois estornadas).
Numerador da regra oficial: chargebacks registrados no período, como medem as bandeiras
([ADR-0020](adr/0020-chargeback-regra-padrao-por-evento.md)); a coorte (chargebacks das
vendas do período) fica como métrica secundária. As duas são métricas ratio no MetricFlow.
No `merchant_summary`, que cobre a história inteira, as duas regras coincidem.

## 6. Custo no BigQuery (alta, custo)

- `revenue_report` é `table`: reconstrói a história inteira a cada execução. Com o pedido de
  atualizar a cada 15 minutos, seriam 96 rebuilds completos por dia.
- `ON t.transaction_id IN UNNEST(s.transaction_ids)` não é um join por igualdade. O BigQuery
  não consegue fazer hash join e avalia cada transação contra cada repasse. No lote 1 já são
  16 mil × 2,9 mil = 47 milhões de comparações. Isso cresce de forma quadrática.
- `stg_transactions` é view sem filtro: cada consulta relê o raw inteiro, incluindo a coluna
  `metadata` (JSON, a mais pesada), mesmo sem usá-la (`SELECT *` no `base`).
- Partição por data, mas sem clustering, e o `merchant_summary` lê a tabela toda.

Detalhes e solução na Parte 6 do README.

## 7. `CURRENT_TIMESTAMP()` como `loaded_at` (média)

Cada execução gera um valor diferente para a mesma linha. Torna o modelo não idempotente,
impede comparar duas execuções e não diz quando o dado chegou. **Correção:** usar
`_ingested_at` da fonte (`_first_ingested_at` e `_last_ingested_at` no fato).

## 8. Merchants direto da fonte, agrupados por nome (média)

O mart lê `source('raw', 'merchants')` sem staging, e o `merchant_summary` agrupa por
`merchant_name`. O nome fantasia muda: no lote 2, M002, M008 e M015 ganham o sufixo
"Express". Como a fonte é sobrescrita, todo o histórico passa a aparecer com o nome novo, e
quem filtra pelo nome antigo perde o merchant. **Correção:** `stg_merchants` e
`dim_merchants`, chave sempre `merchant_id`, nome só como atributo de exibição. O nome não é
copiado para o fato incremental, onde ficaria congelado. Histórico de nomes (SCD 2 com
snapshot) fica como próximo passo.

## 9. Repasses órfãos, não pagos e de transações estornadas (média)

- 17 transações citadas em repasses do lote 1 não existem em `raw.transactions` (chegam só
  no lote 2). O `LEFT JOIN` do legado simplesmente as perde.
- 19 repasses têm `paid_at` nulo (R$ 63,44 em taxas). O legado não distingue pago de
  agendado.
- 341 transações estornadas e 85 contestadas já tinham sido repassadas. Não está claro se a
  taxa é devolvida ao merchant num repasse futuro (não há linha negativa nos dados).

**Correção parcial:** teste de relacionamento com severidade `warn` para repasses órfãos,
flag `is_paid`, teste de que repasse só cobre transação capturada. A política de taxa em
estorno é pergunta para o time financeiro (ver README).

## 10. Dinheiro em FLOAT (baixa)

`amount_cents / 100` **não** é divisão inteira: tanto no BigQuery quanto no DuckDB `/` entre
inteiros devolve FLOAT64. O problema real é usar ponto flutuante para dinheiro: a soma de
todos os valores dá 1.428.378,5899999898 em vez de 1.428.378,59. Pequeno, mas aparece em
conciliação centavo a centavo. **Correção:** centavos inteiros como fonte da verdade e
`DECIMAL(18,2)` (no BigQuery, `NUMERIC`) para reais, pela macro `cents_to_brl`.

**Armadilha na correção.** No DuckDB, `cast(x as decimal(18,2)) / 100` também devolve
DOUBLE (divisão de DECIMAL por inteiro), e a primeira versão da macro caiu nisso: a soma das
taxas dos dois lotes saía `10476.340000000018`. A macro passou a usar `* 0.01`, que mantém
DECIMAL. A taxa em risco, que é uma estimativa com fração de centavo, usa `DECIMAL(18,8)`.

## 11. Sem testes, documentação, freshness ou grão (média)

O `schema.yml` tem só descrições genéricas ("report for revenue"), nenhum teste, nenhum
`loaded_at_field`. Nada teria pego os problemas 1 a 5. A coluna técnica `rn` vaza para o
mart. **Correção:** testes genéricos em todas as chaves, 5 testes singulares de regra de
negócio, freshness na fonte e grão na descrição de cada modelo.

## 12. `partition_by` do BigQuery quebra o dbt-duckdb atual (baixa)

O enunciado diz que o projeto "roda localmente com dbt-duckdb", mas com o dbt-duckdb 1.11 o
`revenue_report` não compila: o adaptador exige `partition_by` como string ou lista, e o
legado passa o dicionário do BigQuery. **Correção:** configs de partição e cluster
condicionadas a `target.type == 'bigquery'`.
