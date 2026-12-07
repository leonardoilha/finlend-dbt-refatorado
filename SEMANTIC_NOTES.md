# SEMANTIC_NOTES — camada semântica para o agente de IA

A camada semântica usa **dbt Semantic Layer / MetricFlow** e fica em [`semantic/`](semantic/):

| Arquivo | Conteúdo |
|---|---|
| `sem_transactions.yml` | semantic model `transactions` sobre `fct_transactions` |
| `sem_settlements.yml` | semantic model `settlements` sobre `fct_settlements` |
| `sem_merchants.yml` | `merchants` (sobre `dim_merchants`) e `reference_dates` (relógio) |
| `metrics.yml` | métricas expostas ao agente |

Escolhi MetricFlow em vez de Cube porque roda dentro do próprio projeto dbt e no DuckDB, sem
servidor. Assim, `mf query --explain` mostra o SQL gerado e as 5 perguntas abaixo foram de
fato executadas. O script [`scripts/perguntas_semanticas.sh`](scripts/perguntas_semanticas.sh)
refaz tudo e grava comando, SQL e resultado em [`resultados/`](resultados/).

## Modelo semântico

### Grão e joins

```
transactions (1 linha por transação) ──merchant──> merchants (1 linha por merchant)
      │
      └──settlement──> settlements (1 linha por repasse) ──merchant──> merchants
reference_dates (1 linha: o "agora" oficial)
```

- `transactions.transaction` é primária; `merchant`, `customer` e `settlement` são
  estrangeiras.
- `settlements.settlement` é primária; `merchant` é estrangeira.
- Todos os joins são muitos-para-um, na direção fato → dimensão. O MetricFlow só faz joins
  nessa direção, então **não há como gerar fan-out** (o erro 2 do legado).

### Tempo e fuso

Todas as dimensões de tempo estão em **horário de Brasília (America/Sao_Paulo, UTC−3, sem
horário de verão desde 2019)**. Os dados brutos estão em UTC; a conversão acontece no dbt
(colunas `*_brt`), e o agente nunca vê UTC.

| Semantic model | Tempo principal (`metric_time`) | Outros tempos |
|---|---|---|
| transactions | `created_at_brt` (data da transação) | `refunded_at_brt`, `chargeback_at_brt` |
| settlements | `settlement_date` (data do repasse) | `paid_at_brt` |

Cada medida declara em qual tempo é agregada. `refunded_transactions` usa `refunded_at_brt`
e `chargebacks_registered` usa `chargeback_at_brt`. Por isso "estornos de hoje" conta os
estornos que aconteceram hoje, e não as vendas de hoje que foram estornadas.

### Medidas e filtros explícitos

| Métrica | O que entra | Tempo |
|---|---|---|
| `captured_transactions` | transações com `is_captured` (capturadas alguma vez, incluindo as depois estornadas ou contestadas). Exclui teste, falha e só autorizada | data da transação |
| `captured_tpv_brl` | soma de `amount_brl` das capturadas | data da transação |
| `net_tpv_brl` | soma de `amount_brl` das que **hoje** estão `captured` (capturado − estornos − chargebacks) | data da transação |
| `chargeback_rate` (**regra oficial**, ADR-0020) | **numerador:** chargebacks registrados no período, de vendas de qualquer data. **Denominador:** capturadas no período. Ratio de somas, nunca média de taxas. É como as bandeiras medem o lojista | numerador pelo momento do chargeback, denominador pela data da transação |
| `chargeback_rate_by_cohort` (secundária) | **numerador:** capturadas no período cujo status atual é `chargeback`. **Denominador:** capturadas no período. Mede a qualidade das vendas do período | data da transação (coorte) |
| `refunded_transactions` | transações com `refunded_at` | momento do estorno |
| `chargebacks_registered` | transações com `chargeback_at` | momento do chargeback |
| `unique_customers` | `COUNT(DISTINCT customer_id)` entre capturadas | data da transação |
| `fee_revenue_brl` | soma de `fee_amount_brl` dos repasses (receita da FinLend) | data do repasse |
| `fee_at_risk_brl` | **estimativa** da taxa sobre vendas desfeitas antes ou depois do repasse (parte proporcional ao valor). Não é receita (ADR-0014) | data do repasse |
| `reversed_before_settlement_transactions`, `reversed_before_settlement_brl` | vendas desfeitas antes do repasse e repassadas mesmo assim | data do repasse |
| `settlement_count`, `settled_net_brl` | repasses e valor líquido repassado | data do repasse |
| `transaction_attempts` | todas as transações reais, inclusive falhas | data da transação |

### Relógio oficial

O enunciado define "agora" como o maior `_ingested_at` de `raw.transactions`. Isso fica em
`rpt_reference_dates`, exposto como `reference_dates`, com os limites de período já
calculados em Brasília. **Passo 0 do agente:** consultar o relógio e só então traduzir
"hoje", "última semana", "último mês" e "este trimestre" em `--start-time` e `--end-time`.

```bash
mf query --group-by reference__as_of_brt,reference__today_brt,reference__previous_week_start,reference__previous_week_end,reference__previous_month_start,reference__previous_month_end,reference__current_quarter_start
```

No lote 1: agora = **20/11/2026 11:49 (Brasília)**, sexta-feira. Última semana = 09/11 a
15/11 (segunda a domingo). Último mês = outubro. Trimestre = 01/10 a 20/11.

## As 5 perguntas sobre o lote 1

Comando, SQL gerado e resultado completo de cada uma estão em `resultados/`. Conferi cada
resultado com uma consulta SQL independente, escrita direto sobre `raw` sem passar pelos
modelos, e todos bateram.

### 1. "Qual o volume de transações Pix do merchant X no último mês?"

Usei X = M002 (Mercado Bom Preco). "Volume" é ambíguo, então a consulta devolve quantidade
e valor.

```bash
mf query --metrics captured_transactions,captured_tpv_brl --group-by merchant,merchant__trade_name \
  --where "{{ Entity('merchant') }} = 'M002' AND {{ Dimension('transaction__payment_method') }} = 'pix'" \
  --start-time 2026-10-01 --end-time 2026-10-31
```

**Resultado:** 24 transações Pix capturadas, **R$ 2.120,53**, em outubro de 2026. Se
"último mês" for lido como últimos 30 dias (21/10 a 20/11), são 30 transações e R$ 2.535,32.
O agente deve dizer qual leitura usou.

### 2. "Quais merchants tiveram taxa de chargeback acima de 2% neste trimestre?"

Regra oficial ([ADR-0020](docs/adr/0020-chargeback-regra-padrao-por-evento.md)):
chargebacks registrados no trimestre sobre vendas capturadas no trimestre, como Visa e
Mastercard medem o lojista. A multa da bandeira recai sobre a credenciadora, então é essa a
leitura de "quem está acima de 2%" que importa para a FinLend.

```bash
mf query --metrics chargeback_rate,chargebacks_registered,captured_transactions \
  --group-by merchant,merchant__trade_name --start-time 2026-10-01 --end-time 2026-11-20 --order -chargeback_rate,merchant
```

O corte de 2% é aplicado pelo agente sobre as 20 linhas devolvidas (motivo na armadilha 6).

**Resultado:** **6 merchants** acima de 2%: M003 Farmácia Vida 6,80% (7 de 103), M017
Hortifruti Verde 4,85% (5 de 103), M020 Brinquedos Ludo 3,95% (3 de 76), M011 Eletro Mais
3,85% (4 de 104), M016 Sapataria Passo 3,42% (4 de 117) e M010 Academia Forma 2,97% (3 de 101).

**Métrica secundária: coorte** (`chargeback_rate_by_cohort`, em
[`resultados/2b_chargeback_trimestre_por_coorte.md`](resultados/2b_chargeback_trimestre_por_coorte.md)).
Das vendas do trimestre, quantas já viraram chargeback: só **M017** (2,91%) e **M011** (2,88%)
passam de 2%. A diferença vem de dois efeitos: o chargeback chega semanas depois da venda, então
a coorte do trimestre corrente ainda vai subir, e o evento conta chargebacks de vendas antigas.
Dos 31 chargebacks registrados no trimestre, só 13 são de vendas do trimestre; os 7 do M003 são
todos de vendas anteriores.

**Como o agente responde:** com a regra oficial, dizendo que é a regra das bandeiras, e com a
coorte em uma linha. Por exemplo: "6 merchants acima de 2% pela regra das bandeiras
(chargebacks registrados no trimestre sobre vendas do trimestre). Pela coorte das vendas do
trimestre são 2, e esse número ainda pode subir." Também avisa que o trimestre está em
andamento e que a base é pequena: com 3 a 7 eventos por merchant, um chargeback a mais ou a
menos muda a classificação.

### 3. "Quanto a FinLend faturou em taxas na última semana?"

```bash
mf query --metrics fee_revenue_brl,settlement_count --start-time 2026-11-09 --end-time 2026-11-15
```

**Resultado:** **R$ 537,80** em taxas, em 124 repasses (segunda 09/11 a domingo 15/11, pela
data do repasse). Lendo "última semana" como últimos 7 dias (14/11 a 20/11), são R$ 469,18.

### 4. "Quantas transações foram estornadas hoje até agora?"

```bash
mf query --metrics refunded_transactions --group-by metric_time__day --start-time 2026-11-20 --end-time 2026-11-20
```

**Resultado:** **3 estornos** em 20/11 até 11:49 (Brasília). São de vendas feitas em 08/11,
12/11 e 14/11.

Esse número é provisório; a defasagem está explicada abaixo. Depois do lote 2, o mesmo dia
20/11 passa a ter **5** estornos, porque 2 chegaram atrasados.

### 5. "Quantos clientes únicos transacionaram neste trimestre? E por merchant?"

```bash
mf query --metrics unique_customers --start-time 2026-10-01 --end-time 2026-11-20
mf query --metrics unique_customers --group-by merchant,merchant__trade_name --start-time 2026-10-01 --end-time 2026-11-20
```

**Resultado:** **1.483 clientes únicos** no trimestre. Por merchant, vai de 75 (M020
Brinquedos Ludo) a 116 (M016 Sapataria Passo); a lista completa está em
`resultados/5b_clientes_unicos_por_merchant.md`. A soma por merchant dá 2.032, e não 1.483,
porque um mesmo cliente compra em vários merchants. Isso está correto, e o agente não pode
somar.

## Pergunta 4 durante o dia (impacto da Parte 4)

`fct_transactions` é incremental e roda a cada 15 minutos. Ao longo do dia, o número de
"estornos de hoje" só cresce, por três motivos:

1. **Atraso do agendamento:** até 15 minutos entre execuções, mais o tempo de execução.
2. **Atraso do ingestor:** medido sobre os dois lotes, o tempo entre o evento (`updated_at`)
   e a chegada (`_ingested_at`) tem mediana de 16 minutos e p95 de 29 minutos. Para estornos,
   o p95 é de 29 minutos.
3. **Cauda longa:** 3,2% das linhas chegam com mais de 3 horas de atraso, 2,4% com mais de
   24 horas, e o pior caso foi de 6 dias. Foi isso que fez o 20/11 ir de 3 para 5 estornos.

**O que o agente deve informar:** "3 estornos hoje, com dados até 11:49 (Brasília). Eventos
costumam chegar em até 30 minutos, então os últimos ~45 minutos podem estar incompletos, e
o número de hoje ainda pode subir." O horário vem de `reference__as_of_brt`. Para dias
passados, o número só deve ser tratado como estável depois de alguns dias.

## Perguntas que o modelo responde

- Volume (quantidade e R$) de transações capturadas por merchant, meio de pagamento,
  bandeira, adquirente, parcelas e qualquer período em dia, semana, mês ou trimestre.
- TPV bruto e líquido, estornos e chargebacks por data da venda ou do evento.
- Taxa de chargeback por merchant e período: regra das bandeiras (oficial) e coorte.
- Receita de taxas da FinLend por merchant e período, pagos ou agendados.
- Clientes únicos por período e merchant.
- Qual é o "agora" dos dados.

## Perguntas que o modelo **não** responde com segurança

| Pergunta | Por quê | O que faltaria |
|---|---|---|
| Receita de taxas por meio de pagamento ou por transação | A taxa vem por repasse, não por transação | Taxa por transação na fonte, ou uma regra de rateio aprovada pelo financeiro |
| Receita de taxas "de hoje" | Taxa só existe quando o repasse é gerado (D+1 ou mais) | Tabela de MDR contratado por merchant para estimar a receita na captura |
| Valor estornado parcial | A fonte só traz o status; assumimos estorno integral | Valor do estorno no evento |
| Taxa de chargeback exatamente como a Mastercard calcula (chargebacks do mês / vendas do mês anterior) | A regra oficial usa vendas do mesmo período | Métrica derivada com `offset_window` de 1 mês, se Risco precisar reproduzir o relatório da bandeira |
| Vendas do merchant pelo nome que ele tinha na época | `merchants` é sobrescrita, sem histórico | Snapshot (SCD 2) de merchants |
| A taxa é devolvida quando a transação é estornada depois do repasse? | Não há linha negativa nos repasses | Regra do financeiro |
| Qualquer coisa em tempo real abaixo de ~30 min | Atraso do ingestor | Streaming na ingestão |

## Armadilhas e como o modelo as impede

1. **Contar linhas do log em vez de transações.** `raw.transactions` tem cerca de 2 linhas
   por transação. A camada semântica só expõe `fct_transactions`, com uma linha por
   transação, e o staging tem `llm_hint` dizendo para não contar ali.
2. **"Volume" incluindo falhas e autorizações pendentes.** A métrica padrão é
   `captured_transactions`. `transaction_attempts` existe, mas a descrição diz que
   raramente é o que o usuário quer.
3. **Chamar TPV de receita.** "Faturamento" e "receita" da FinLend são `fee_revenue_brl`. A
   descrição de `net_tpv_brl` diz explicitamente que não é receita.
4. **Somar a taxa do repasse por transação.** Não existe medida de taxa no semantic model de
   transações, e o join é sempre muitos-para-um.
5. **Dia em UTC.** Todas as dimensões de tempo já estão em Brasília. Contando por dia UTC, a
   pergunta 4 daria 4 estornos em vez de 3.
6. **Filtro de métrica ignora o período.** Testei
   `--where "{{ Metric('chargeback_rate', group_by=['merchant']) }} > 0.02"`. O MetricFlow
   calcula a métrica do filtro **sobre toda a história**, não sobre o trimestre pedido, e
   devolveu 3 merchants (M003, M011 e M017, os que passam de 2% na história) em vez de 6:
   M020, M016 e M010 ficaram de fora (de 1,13% a 1,34% na história, de 2,97% a 3,95% no trimestre).
   Agrupar o filtro por
   `metric_time__quarter` não é suportado. Regra para o agente: em filtros de limiar
   ("acima de X%"), consultar a métrica agrupada e filtrar o resultado.
7. **Estornos de hoje pela data da venda.** "Status refunded e criada hoje" dá 0. A métrica
   `refunded_transactions` agrega por `refunded_at_brt`.
8. **Somar clientes únicos.** A descrição de `unique_customers` diz que a métrica não é
   aditiva (2.032 contra 1.483).
9. **Filtrar merchant pelo nome.** O nome muda (no lote 2, "Mercado Bom Preco" vira
   "Mercado Bom Preco Express"). O `llm_hint` de `dim_merchants` manda resolver o nome para
   `merchant_id` e filtrar pela entidade.
10. **"Agora" pelo relógio do sistema.** Os dados param em 20/11. Com `current_date`, o agente
    responderia "zero estornos hoje" em 07/12. O relógio oficial é `reference_dates`.
11. **Média de taxas.** `chargeback_rate` é uma métrica do tipo ratio: o MetricFlow soma
    numerador e denominador no grão pedido e só depois divide.

## O que falta para uma camada semântica completa

1. **Servir via API** (dbt Cloud Semantic Layer ou um servidor MCP sobre o MetricFlow) com
   as métricas como ferramentas do agente, em vez de CLI.
2. **Saved queries** para as perguntas frequentes e um conjunto de avaliação com
   pergunta → consulta esperada, para medir a acurácia do agente.
3. **Calendário de negócio** na time spine (dias úteis, feriados, semana fiscal) e spine
   horária para a receita intradiária.
4. **Snapshot de merchants** (SCD 2) para análises pelo nome histórico.
5. **Taxa por transação** (ou MDR contratado) para receita por meio de pagamento e
   estimativa de receita do dia.
6. **Governança:** controle de acesso a `customer_id` (PII), dono por métrica e versionamento
   das definições (a troca da taxa de chargeback oficial de coorte para evento, no ADR-0020,
   foi uma mudança de definição que muda resposta e precisa de aviso aos usuários).
7. **Freshness exposta ao agente:** um campo de "dados até" em toda resposta, não só por
   convenção.
