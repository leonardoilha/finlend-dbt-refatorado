# SEMANTIC_NOTES — cérebro do repositório para o agente de IA

Este arquivo é o que o agente de IA precisa saber **antes** de consultar os dados: que tabelas
existem, como se ligam, quais regras de negócio valem, o que cada termo quer dizer, que erros
evitar e o que o modelo não responde. Ele não traz respostas prontas: toda resposta sai de uma
consulta à camada semântica, feita na hora, com o relógio oficial.

Cada regra aponta para o ADR que a originou, em [`docs/adr/`](docs/adr/README.md). Quando uma
regra e um ADR parecerem divergir, vale o ADR mais recente que estiver com status Aceita.

- Camada semântica: **MetricFlow**, em [`semantic/`](semantic/)
  ([ADR-0007](docs/adr/0007-camada-semantica-metricflow.md)).
- Arquitetura: bronze (`staging`) → prata (`intermediate`) → ouro (`marts`); o agente só lê o
  ouro, via camada semântica ([ADR-0019](docs/adr/0019-arquitetura-medalhao.md)).

## Passo 0: o relógio oficial

"Agora" **não** é o relógio do sistema. É o maior `_ingested_at` de `raw.transactions`,
convertido para Brasília ([ADR-0005](docs/adr/0005-datas-de-negocio-em-brasilia.md)). Antes de
qualquer pergunta com tempo relativo, o agente consulta `reference_dates` e só então traduz
"hoje", "última semana", "último mês" e "este trimestre" em `--start-time` e `--end-time`:

```bash
mf query --group-by reference__as_of_brt,reference__today_brt,reference__previous_week_start,reference__previous_week_end,reference__previous_month_start,reference__previous_month_end,reference__current_quarter_start
```

Toda resposta diz "dados até HH:MM (Brasília)", com o horário de `reference__as_of_brt`
([ADR-0018](docs/adr/0018-orquestracao-dbt-cloud-e-slo.md)).

## 1. Mapa de tabelas

Ouro (o que o agente e os analistas leem):

| Tabela | Grão e chave | Origem | Atualização | Para que serve | Semantic model |
|---|---|---|---|---|---|
| `fct_transactions` | uma linha por transação; `transaction_id` | `int_transactions` | incremental a cada 15 min ([ADR-0006](docs/adr/0006-incremental-por-ingested-at.md), [ADR-0018](docs/adr/0018-orquestracao-dbt-cloud-e-slo.md)) | volume, TPV, estornos, chargebacks, clientes únicos, taxa em risco. Estado atual da transação, datas em Brasília | `transactions` |
| `fct_settlements` | uma linha por repasse; `settlement_id` | `int_settlements` | tabela, a cada execução | **única fonte da receita de taxas** ([ADR-0004](docs/adr/0004-receita-de-taxas-no-grao-do-repasse.md)) | `settlements` |
| `dim_merchants` | uma linha por merchant; `merchant_id` | `int_merchants` | tabela, a cada execução; estado atual, sem histórico ([ADR-0010](docs/adr/0010-historico-de-merchants.md)) | nome fantasia, razão social, MCC | `merchants` |
| `fct_transaction_status_history` | um intervalo de status por transação; `status_interval_id` (transação, status, `valid_from`) | `int_transaction_status_history` | incremental ([ADR-0012](docs/adr/0012-historico-de-status-com-valid-from-valid-to.md)) | "qual era o status no instante X" e "quanto tempo ficou em cada status" | nenhum (só SQL) |
| `rpt_reference_dates` | uma linha; `reference_id` = 1 | `int_reference_clock` | tabela, a cada execução | relógio oficial e limites de período em Brasília ([ADR-0005](docs/adr/0005-datas-de-negocio-em-brasilia.md)) | `reference_dates` |
| `merchant_summary` | uma linha por merchant; `merchant_id` | `dim_merchants`, `fct_transactions`, `fct_settlements` (ouro → ouro, [ADR-0019](docs/adr/0019-arquitetura-medalhao.md)) | tabela, a cada execução | resumo da história inteira, sem período. Substitui o legado | nenhum |
| `metricflow_time_spine` | um dia; `date_day` | gerada | tabela | calendário do MetricFlow | (interna) |

Prata (uso interno, em UTC; o agente **não** lê, [ADR-0015](docs/adr/0015-intermediate-utc-e-marts-em-brasilia.md)):

| Tabela | Grão | Papel |
|---|---|---|
| `int_transactions` | uma linha por transação | estado do incremental em UTC: "dobra" dos eventos de status e vínculo com o repasse ([ADR-0003](docs/adr/0003-grao-e-status-atual-por-updated-at.md), [ADR-0006](docs/adr/0006-incremental-por-ingested-at.md)) |
| `int_transaction_status_history` | um intervalo de status | intervalos `[valid_from, valid_to)` em UTC, incremental ([ADR-0012](docs/adr/0012-historico-de-status-com-valid-from-valid-to.md)) |
| `int_settlements` | um repasse | repasse em UTC e centavos |
| `int_merchants` | um merchant | cadastro em UTC |
| `int_reference_clock` | uma linha | "agora" em UTC |

Bronze: `stg_transactions__status_events` é o **log** de eventos (uma linha por entrega, com
reentregas e fora de ordem), não uma tabela de transações. `stg_settlement_transactions` é a
ponte repasse ↔ transação, uma linha por par.

## 2. Relacionamentos e cardinalidade

```
transactions (1 por transação) ──merchant (N:1)──> merchants (1 por merchant)
      │
      └──settlement (N:1)──> settlements (1 por repasse) ──merchant (N:1)──> merchants
reference_dates (1 linha, sem join: consultada à parte)
fct_transaction_status_history (N por transação) ──transaction_id (N:1)──> fct_transactions
```

- Uma transação está em no máximo um repasse; um repasse cobre várias transações
  ([ADR-0004](docs/adr/0004-receita-de-taxas-no-grao-do-repasse.md)).
- `customer` é entidade estrangeira em `transactions`, sem tabela de clientes.

**Joins permitidos** (sempre muitos-para-um, fato → dimensão):

- `transactions` → `merchants` e `settlements` → `merchants`, para nome e MCC.
- `transactions` → `settlements`, para usar **dimensões** do repasse (ex.: `settlement__is_paid`)
  em métricas de transação.
- `fct_transaction_status_history` → `fct_transactions`, em SQL, para atributos da transação.

**Joins proibidos:**

- **Taxa do repasse levada para a transação** (fan-out). A taxa é do repasse inteiro; juntar
  `fct_settlements` às transações e somar `fee_amount_*` repete a taxa uma vez por transação.
  Era o erro 2 do legado. Não existe medida de taxa em `transactions`, e `settlements` não
  tem entidade `transaction`, então o MetricFlow não gera esse join
  ([ADR-0004](docs/adr/0004-receita-de-taxas-no-grao-do-repasse.md)).
- **Somar valores a partir do histórico de status**: uma transação tem várias linhas em
  `fct_transaction_status_history` ([ADR-0012](docs/adr/0012-historico-de-status-com-valid-from-valid-to.md)).
- **Contar a partir do log** (`stg_transactions__status_events` ou `raw.transactions`): há
  cerca de duas linhas por transação, mais reentregas ([ADR-0003](docs/adr/0003-grao-e-status-atual-por-updated-at.md)).
- **Ler a prata (`int_*`) ou o bronze para responder ao usuário** ([ADR-0019](docs/adr/0019-arquitetura-medalhao.md)).

## 3. Regras de negócio por tabela

### `fct_transactions` / semantic model `transactions`

- Sem transações de teste. Inclui só autorizadas e falhas: "transação realizada" é
  `is_captured = true` ([ADR-0003](docs/adr/0003-grao-e-status-atual-por-updated-at.md)).
- `current_status` é o do evento mais recente por `updated_at` (quando aconteceu), não por
  `_ingested_at` (quando chegou), com desempate por precedência
  `authorized < captured/failed < refunded < chargeback` ([ADR-0003](docs/adr/0003-grao-e-status-atual-por-updated-at.md)).
- `is_captured` = capturada **alguma vez**, inclusive as depois estornadas ou contestadas. É a
  base de volume e do denominador da taxa de chargeback ([ADR-0007](docs/adr/0007-camada-semantica-metricflow.md)).
- Estorno é integral: a fonte só traz o status, não o valor estornado (suposição sem ADR,
  registrada no [README](README.md)).
- Dinheiro: `amount_cents` (inteiro) é a fonte da verdade; `amount_brl` é DECIMAL(18,2).
- Tempo principal: `created_at_brt`. Estornos agregam por `refunded_at_brt` e chargebacks
  por `chargeback_at_brt` ([ADR-0005](docs/adr/0005-datas-de-negocio-em-brasilia.md)).
- `fee_at_risk_brl` é **estimativa** da taxa sobre venda desfeita antes ou depois do repasse
  (parte proporcional ao valor), agregada pela data do repasse. Não é receita e não se
  subtrai da receita sem o financeiro ([ADR-0014](docs/adr/0014-taxa-em-risco-e-repasse-de-venda-estornada.md)).
- `is_reversed_before_settlement`: venda desfeita antes do repasse e repassada mesmo assim.
  Sinal de conciliação, não erro ([ADR-0014](docs/adr/0014-taxa-em-risco-e-repasse-de-venda-estornada.md)).
- O nome do merchant **não** fica no fato: vem sempre de `dim_merchants`
  ([ADR-0006](docs/adr/0006-incremental-por-ingested-at.md), [ADR-0010](docs/adr/0010-historico-de-merchants.md)).

### `fct_settlements` / semantic model `settlements`

- Receita da FinLend = soma de `fee_amount_brl`, reconhecida na `settlement_date`, pago ou não.
  `is_paid` filtra só os pagos ([ADR-0004](docs/adr/0004-receita-de-taxas-no-grao-do-repasse.md)).
- `settlement_date` já é data de negócio (sem hora), assumida em Brasília.
- Receita não tem quebra por transação, meio de pagamento ou bandeira: a taxa vem por repasse.

### `dim_merchants` / semantic model `merchants`

- Estado atual (SCD tipo 1): o `trade_name` muda entre cargas (ex.: ganha o sufixo
  "Express") e relatórios históricos mostram o nome atual ([ADR-0010](docs/adr/0010-historico-de-merchants.md)).

### `fct_transaction_status_history`

- Intervalo meio aberto `[valid_from_brt, valid_to_brt)`; `valid_to_brt` nulo e
  `is_current = true` na linha atual. Status no instante X:
  `valid_from_brt <= X and (valid_to_brt > X or valid_to_brt is null)`. Para o status atual,
  prefira `fct_transactions.current_status` ([ADR-0012](docs/adr/0012-historico-de-status-com-valid-from-valid-to.md)).

### `rpt_reference_dates` / semantic model `reference_dates`

- Semana de segunda a domingo; "última semana" = semana completa anterior. "Último mês" =
  mês-calendário completo anterior. "Este trimestre" = do início do trimestre até hoje
  ([ADR-0005](docs/adr/0005-datas-de-negocio-em-brasilia.md)).

### `merchant_summary`

- História inteira, sem período. Nele, taxa de chargeback por evento e por coorte coincidem.
  Para qualquer pergunta com período, use as métricas da camada semântica
  ([ADR-0020](docs/adr/0020-chargeback-regra-padrao-por-evento.md)).

## 4. Glossário

| Termo do usuário | Significado no modelo | Métrica | Origem |
|---|---|---|---|
| Volume de transações | quantidade de transações capturadas. "Volume" é ambíguo: responder quantidade **e** valor | `captured_transactions` + `captured_tpv_brl` | [ADR-0007](docs/adr/0007-camada-semantica-metricflow.md) |
| TPV bruto / volume financeiro | soma do valor das capturadas, pela data da venda | `captured_tpv_brl` | [ADR-0007](docs/adr/0007-camada-semantica-metricflow.md) |
| TPV líquido | capturado − estornos − chargebacks, pelo estado atual. Volume do merchant, **não** é receita | `net_tpv_brl` | [ADR-0004](docs/adr/0004-receita-de-taxas-no-grao-do-repasse.md) |
| Receita / faturamento da FinLend | taxas retidas nos repasses, pela data do repasse | `fee_revenue_brl` | [ADR-0004](docs/adr/0004-receita-de-taxas-no-grao-do-repasse.md) |
| Taxa em risco | estimativa da taxa que pode ser devolvida em vendas desfeitas | `fee_at_risk_brl` | [ADR-0014](docs/adr/0014-taxa-em-risco-e-repasse-de-venda-estornada.md) |
| Taxa de chargeback | **regra oficial (bandeiras):** chargebacks registrados no período ÷ capturadas no período | `chargeback_rate` | [ADR-0020](docs/adr/0020-chargeback-regra-padrao-por-evento.md) |
| Chargeback da coorte | capturadas no período que hoje estão em chargeback ÷ capturadas no período | `chargeback_rate_by_cohort` (secundária) | [ADR-0020](docs/adr/0020-chargeback-regra-padrao-por-evento.md) |
| Estornos (de um período) | estornos pelo momento do estorno | `refunded_transactions` | [ADR-0005](docs/adr/0005-datas-de-negocio-em-brasilia.md) |
| Chargebacks registrados | chargebacks pelo momento do registro | `chargebacks_registered` | [ADR-0020](docs/adr/0020-chargeback-regra-padrao-por-evento.md) |
| Clientes únicos | `customer_id` distintos entre capturadas; **não aditivo** | `unique_customers` | [ADR-0007](docs/adr/0007-camada-semantica-metricflow.md) |
| Tentativas | todas as transações reais, inclusive falhas | `transaction_attempts` | [ADR-0007](docs/adr/0007-camada-semantica-metricflow.md) |
| Repasses / valor repassado | quantidade de repasses e líquido pago aos merchants | `settlement_count`, `settled_net_brl` | [ADR-0004](docs/adr/0004-receita-de-taxas-no-grao-do-repasse.md) |
| Repasse de venda já desfeita | vendas desfeitas antes do repasse e repassadas mesmo assim | `reversed_before_settlement_transactions`, `reversed_before_settlement_brl` | [ADR-0014](docs/adr/0014-taxa-em-risco-e-repasse-de-venda-estornada.md) |
| Agora | maior `_ingested_at` de `raw.transactions`, em Brasília | `reference__as_of_brt` | [ADR-0005](docs/adr/0005-datas-de-negocio-em-brasilia.md) |
| Hoje | `reference__today_brt`, até `reference__as_of_brt` | — | [ADR-0005](docs/adr/0005-datas-de-negocio-em-brasilia.md) |
| Última semana | segunda a domingo da semana anterior | `reference__previous_week_start` a `reference__previous_week_end` | [ADR-0005](docs/adr/0005-datas-de-negocio-em-brasilia.md) |
| Último mês | mês-calendário anterior completo | `reference__previous_month_start` a `reference__previous_month_end` | [ADR-0005](docs/adr/0005-datas-de-negocio-em-brasilia.md) |
| Este trimestre | do início do trimestre até hoje | `reference__current_quarter_start` a `today_brt` | [ADR-0005](docs/adr/0005-datas-de-negocio-em-brasilia.md) |
| Merchant X | resolver o nome para `merchant_id` e filtrar pela entidade `merchant` | — | [ADR-0010](docs/adr/0010-historico-de-merchants.md) |
| Pix | `transaction__payment_method = 'pix'` (minúsculas) | — | `fct_transactions.yml` |

Fuso: todas as dimensões de tempo estão em **America/Sao_Paulo** (UTC−3, sem horário de verão
desde 2019). O agente nunca vê UTC ([ADR-0005](docs/adr/0005-datas-de-negocio-em-brasilia.md),
[ADR-0015](docs/adr/0015-intermediate-utc-e-marts-em-brasilia.md)).

## 5. Armadilhas: regras para o agente

1. **Conte transações em `fct_transactions`, nunca no log.** `raw.transactions` e
   `stg_transactions__status_events` têm várias linhas por transação
   ([ADR-0003](docs/adr/0003-grao-e-status-atual-por-updated-at.md)).
2. **Use `captured_transactions` para "volume", nunca `transaction_attempts`**, que inclui
   falhas e autorizações pendentes ([ADR-0007](docs/adr/0007-camada-semantica-metricflow.md)).
3. **Chame de receita só `fee_revenue_brl`, nunca TPV** (`captured_tpv_brl`, `net_tpv_brl`)
   ([ADR-0004](docs/adr/0004-receita-de-taxas-no-grao-do-repasse.md)).
4. **Some taxa só em `settlements`, nunca a partir de linhas de transação** (fan-out)
   ([ADR-0004](docs/adr/0004-receita-de-taxas-no-grao-do-repasse.md)).
5. **Use as dimensões `*_brt` e o dia de Brasília, nunca o dia UTC.** Perto da meia-noite, o
   dia UTC muda a contagem ([ADR-0005](docs/adr/0005-datas-de-negocio-em-brasilia.md)).
6. **Em perguntas de limiar ("acima de X%"), consulte a métrica agrupada no período e filtre o
   resultado; nunca use `--where "{{ Metric(...) }} > X"`.** O MetricFlow calcula a métrica do
   filtro sobre toda a história, ignorando o período pedido, e devolve outros merchants.
   Agrupar o filtro por `metric_time__quarter` não é suportado
   ([ADR-0007](docs/adr/0007-camada-semantica-metricflow.md)).
7. **Conte estornos e chargebacks de um período pelo momento do evento
   (`refunded_transactions`, `chargebacks_registered`), nunca por "status atual + data da
   venda"** ([ADR-0005](docs/adr/0005-datas-de-negocio-em-brasilia.md)).
8. **Consulte `unique_customers` no grão pedido, nunca some** clientes únicos entre merchants
   ou meses: o mesmo cliente compra em vários ([ADR-0007](docs/adr/0007-camada-semantica-metricflow.md)).
9. **Filtre merchant pelo `merchant_id`, nunca pelo nome.** Resolva o nome em `dim_merchants`
   (ILIKE em `trade_name`), confirme o id e filtre a entidade
   ([ADR-0010](docs/adr/0010-historico-de-merchants.md)).
10. **Tire "agora" de `reference_dates`, nunca de `current_date` ou do relógio do sistema.**
    Os dados param no último lote carregado ([ADR-0005](docs/adr/0005-datas-de-negocio-em-brasilia.md)).
11. **Use as métricas ratio (`chargeback_rate`, `chargeback_rate_by_cohort`), nunca média de
    taxas.** O MetricFlow soma numerador e denominador no grão pedido e depois divide
    ([ADR-0007](docs/adr/0007-camada-semantica-metricflow.md)).
12. **Responda "taxa de chargeback" com `chargeback_rate` e diga que é a regra das bandeiras;
    mostre a coorte em uma linha. Nunca devolva a escolha da regra ao usuário.** Avise que a
    coorte de um período em andamento ainda vai subir e que poucos eventos por merchant tornam
    a classificação instável ([ADR-0020](docs/adr/0020-chargeback-regra-padrao-por-evento.md),
    substitui o [ADR-0017](docs/adr/0017-chargeback-duas-regras-e-agente-pergunta.md)).
13. **Diga qual leitura de período usou e cite a alternativa** (ex.: mês-calendário contra
    últimos 30 dias; semana segunda a domingo contra últimos 7 dias), nunca escolha em silêncio
    ([ADR-0005](docs/adr/0005-datas-de-negocio-em-brasilia.md)).
14. **Use `fee_at_risk_brl` como exposição, nunca subtraia da receita**
    ([ADR-0014](docs/adr/0014-taxa-em-risco-e-repasse-de-venda-estornada.md)).
15. **Use `merchant_summary` só para "na história toda", nunca para um período**
    ([ADR-0020](docs/adr/0020-chargeback-regra-padrao-por-evento.md)).
16. **Ordene de forma determinística quando houver empate** (ex.:
    `--order -chargeback_rate,merchant`) ([ADR-0007](docs/adr/0007-camada-semantica-metricflow.md)).

## 6. Limites do modelo e freshness

<a id="pergunta-4-durante-o-dia-impacto-da-parte-4"></a>

### Defasagem: números de hoje são provisórios

`fct_transactions` é incremental e roda a cada 15 minutos, com janela em `_ingested_at`
([ADR-0006](docs/adr/0006-incremental-por-ingested-at.md),
[ADR-0018](docs/adr/0018-orquestracao-dbt-cloud-e-slo.md)). Números do dia só crescem, por três
motivos:

1. **Agendamento:** até 15 minutos entre execuções, mais o tempo de execução. SLO do dbt:
   ≤ 15 min em 95% das execuções.
2. **Ingestor:** o atraso entre o evento (`updated_at`) e a chegada (`_ingested_at`) tem
   mediana de 16 min e p95 de 29 min. Meta ponta a ponta: ≤ 45 min em 95%.
3. **Cauda longa:** uma parte pequena das linhas chega horas ou dias depois. Dias passados
   ainda podem mudar.

**O que o agente diz:** o número, "dados até HH:MM (Brasília)", e que os últimos ~45 minutos
podem estar incompletos. Para dias passados, trate o número como estável só depois de alguns
dias. Correções: reconciliação diária com full refresh da cadeia afetada quando há
divergência ([ADR-0016](docs/adr/0016-reconciliacao-diaria-do-incremental.md)); a execução de
15 min só regrava os últimos 35 dias, e a diária cobre o resto
([ADR-0018](docs/adr/0018-orquestracao-dbt-cloud-e-slo.md)).

Freshness da fonte (`raw.yml`): `transactions` alerta com 1h sem dados e erra com 6h;
`settlements` alerta com 30h e erra com 54h; `merchants` não tem freshness (cadastro
sobrescrito).

### O que o modelo responde

- Volume (quantidade e R$) de transações capturadas por merchant, meio de pagamento, bandeira,
  adquirente, parcelas e período (dia, semana, mês, trimestre).
- TPV bruto e líquido, estornos e chargebacks por data da venda ou do evento.
- Taxa de chargeback por merchant e período (regra das bandeiras e coorte).
- Receita de taxas por merchant e período, paga ou agendada; taxa em risco.
- Clientes únicos por período e merchant.
- Status de uma transação em um instante passado (SQL em `fct_transaction_status_history`).
- Qual é o "agora" dos dados.

### O que o modelo não responde com segurança

| Pergunta | Por quê | O que faltaria | Origem |
|---|---|---|---|
| Receita por meio de pagamento ou por transação | taxa vem por repasse | taxa por transação na fonte ou regra de rateio do financeiro | [ADR-0004](docs/adr/0004-receita-de-taxas-no-grao-do-repasse.md) |
| Receita "de hoje" | taxa só existe quando o repasse é gerado (D+1 ou mais) | MDR contratado por merchant | [ADR-0004](docs/adr/0004-receita-de-taxas-no-grao-do-repasse.md) |
| Valor de estorno parcial | fonte só traz o status | valor do estorno no evento | suposição sem ADR, registrada no [README](README.md) |
| Chargeback exatamente como a Mastercard (vendas do mês anterior) | regra oficial usa vendas do mesmo período | métrica derivada com `offset_window` | [ADR-0020](docs/adr/0020-chargeback-regra-padrao-por-evento.md) |
| Vendas pelo nome que o merchant tinha na época | `merchants` é sobrescrita | snapshot (SCD 2) | [ADR-0010](docs/adr/0010-historico-de-merchants.md) |
| A taxa é devolvida no estorno depois do repasse? | não há linha negativa nos repasses | regra do financeiro | [ADR-0014](docs/adr/0014-taxa-em-risco-e-repasse-de-venda-estornada.md) |
| Tempo real abaixo de ~30 min | atraso do ingestor | streaming na ingestão | [ADR-0018](docs/adr/0018-orquestracao-dbt-cloud-e-slo.md) |

Nesses casos o agente diz que o modelo não responde, explica por quê em uma frase e não
inventa uma aproximação.

### O que falta para uma camada semântica completa

1. Servir as métricas por API (dbt Cloud Semantic Layer ou servidor MCP) em vez de CLI.
2. Saved queries e um conjunto de avaliação pergunta → consulta esperada.
3. Calendário de negócio (dias úteis, feriados) e spine horária.
4. Snapshot de merchants ([ADR-0010](docs/adr/0010-historico-de-merchants.md)).
5. Taxa por transação ou MDR contratado.
6. Governança: acesso a `customer_id` (PII), dono por métrica e versionamento das definições
   (a troca da regra oficial de chargeback no [ADR-0020](docs/adr/0020-chargeback-regra-padrao-por-evento.md)
   mudou respostas).
7. "Dados até" como campo de toda resposta, não só por convenção.

## Onde estão os resultados

Comando, SQL gerado e resultado das perguntas do enunciado ficam em [`resultados/`](resultados/),
gerados por [`scripts/perguntas_semanticas.sh`](scripts/perguntas_semanticas.sh). Este arquivo
não os repete: o agente deve chegar às respostas consultando a camada semântica.
