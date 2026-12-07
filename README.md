# FinLend — projeto dbt refatorado

Solução do teste técnico de Analytics Engineer Pleno. O projeto parte do legado descrito no
enunciado ([`legacy/`](legacy/)) e entrega:

| Parte | Onde |
|---|---|
| 1. Diagnóstico | [`docs/diagnostico.md`](docs/diagnostico.md) |
| 2. Refatoração + testes | `models/`, `tests/` e a [seção abaixo](#parte-2--refatoração-seletiva) |
| 3. Camada semântica | [`semantic/`](semantic/), [`SEMANTIC_NOTES.md`](SEMANTIC_NOTES.md), [`resultados/`](resultados/) |
| 4. Incremental | [`models/intermediate/int_transactions.sql`](models/intermediate/int_transactions.sql), [`models/marts/fct_transactions.sql`](models/marts/fct_transactions.sql), [`scripts/provar_invariante.py`](scripts/provar_invariante.py) e a [seção abaixo](#parte-4--near-real-time) |
| 5. Decisões | [seção abaixo](#parte-5--decisões), [ADRs](docs/adr/README.md) e [mapa de decisões por etapa](docs/roadmap_decisoes.md) |
| 6. Extra: custo | [seção abaixo](#parte-6-extra--por-que-a-conta-do-bigquery-triplicou) |
| Impacto e ROI | [seção abaixo](#impacto-e-roi) |

## Impacto e ROI

Resumo do que as mudanças corrigem e quanto valem. Valores em R$ vêm do lote 1 (amostra de 20
lojistas); valores em US$ dependem de um cenário ilustrativo ⚠️ (explicado abaixo).

### Números que estavam errados (lote 1)

| Indicador | Legado | Correto | O que muda |
|---|---|---|---|
| Receita de taxas | R$ 29.534 | R$ 10.070 | Legado inflava 2,93x: R$ 19,5 mil de receita que não existe |
| TPV | R$ 612 mil ou R$ 530 mil | R$ 571 mil | Legado oscilava R$ 81,7 mil entre execuções; agora é determinístico |
| Chargebacks | 0 | 85 | Lojista M017 aparecia com 0%; o real é 4,8% |
| Vendas no dia certo | 79,1% | 100% | 1.460 vendas (R$ 134 mil) caíam no dia errado por fuso; "hoje" saía 64% inflado |
| Status da transação | aleatório | determinístico | 441 estornos ficavam escondidos |

### Dinheiro que não aparecia

- **R$ 9.089,78** em 115 vendas estornadas antes do repasse e repassadas mesmo assim
  ([ADR-0014](docs/adr/0014-taxa-em-risco-e-repasse-de-venda-estornada.md)).
- **R$ 662,91** de taxa em risco, 6,6% da receita de taxas.
- **Chargeback acima de 2%:** 6 lojistas pela regra por evento contra 2 pela regra por coorte; o
  agente mostra as duas e pergunta qual vale
  ([ADR-0017](docs/adr/0017-chargeback-duas-regras-e-agente-pergunta.md)).

### Custo de BigQuery ⚠️

Cenário ilustrativo: 1 milhão de transações por dia, 6 meses de histórico, US$ 6,25 por TiB lido,
execução a cada 15 minutos.

| | Legado (full refresh a cada execução) | Novo (incremental + reconciliação diária) |
|---|---|---|
| Volume lido | ~8,6 TB/dia | dezenas de GB/dia + ~66 GB da reconciliação |
| Custo mensal | ~US$ 1.470 | ~US$ 20 a 30 |

Conta do legado: ~8,6 TB/dia × 30 dias ≈ 235 TiB/mês × US$ 6,25 ≈ US$ 1.470. Economia estimada:
**~US$ 1.440/mês (~US$ 17 mil/ano)**. As causas do custo estão na
[Parte 6](#parte-6-extra--por-que-a-conta-do-bigquery-triplicou) e o custo da reconciliação no
[ADR-0016](docs/adr/0016-reconciliacao-diaria-do-incremental.md).

### Operação

- Reconstrução completa a cada execução → incremental dentro do SLO de 15 min no dbt; atraso
  ponta a ponta p95 de 40,5 min, dominado pelo ingestor
  ([ADR-0018](docs/adr/0018-orquestracao-dbt-cloud-e-slo.md)).
- Transação atrasada que escapa da janela incremental é corrigida em até 24h pela reconciliação.
- 132 testes sobre 16 modelos, prova da invariante incremental = full refresh na CI e sintaxe
  BigQuery validada sem conexão.

### Ordem de importância

1. Receita de taxas correta (era quase o triplo).
2. Números estáveis entre execuções.
3. Custo de BigQuery.
4. Chargeback visível por lojista.
5. Vendas no dia certo (fuso de Brasília).
6. Reconciliação dos R$ 9 mil repassados indevidamente.
7. Dados em quase tempo real.

## Como rodar

```bash
python -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt
export DBT_PROFILES_DIR=.

python scripts/carregar_lote.py 1        # carrega o lote 1 no schema raw (finlend.duckdb)
dbt build                                # 16 modelos + 132 testes (esperado: 2 avisos, ver abaixo)

./scripts/perguntas_semanticas.sh        # Parte 3: as 5 perguntas no MetricFlow -> resultados/
python scripts/provar_invariante.py      # Parte 4: incremental == full refresh (sai 1 se diferente)
python scripts/demonstrar_reconciliacao.py  # Parte 4: linha perdida é acusada e corrigida (ADR-0016)
python scripts/medir_slo.py --runs target/run_results.json --db finlend.duckdb  # SLO (ADR-0018)

# Opcional, em outro ambiente: SQL compilado para BigQuery é válido (sem conexão)
# pip install -r requirements-bigquery.txt && python scripts/validar_bigquery.py

# Opcional: medir o legado (Parte 1)
dbt run -s tag:legacy --vars '{enable_legacy: true}'
python scripts/demonstrar_nao_determinismo.py
```

Versões testadas: dbt-core 1.12.8, dbt-duckdb 1.11.1, dbt-metricflow 0.16.0, DuckDB 2.0.

O `dbt build` sobre o lote 1 roda 16 modelos e 132 testes, com 130 testes ok e **2 avisos intencionais**:

- 17 transações aparecem em repasses do lote 1 mas só chegam no lote 2. O teste de
  relacionamento tem severidade `warn` porque isso é atraso do ingestor, não erro do modelo.
  Depois do lote 2 o aviso some.
- 115 vendas foram estornadas ou contestadas antes da data do repasse e repassadas mesmo assim
  (R$ 9.089,78, quase todas no crédito, que repassa em D+30). É sinal de conciliação para o
  financeiro, não erro do modelo ([ADR-0014](docs/adr/0014-taxa-em-risco-e-repasse-de-venda-estornada.md)).

## Arquitetura

Medalhão ([ADR-0019](docs/adr/0019-arquitetura-medalhao.md)): staging = **bronze** (1:1 com a
fonte), intermediate = **prata** (entidades em UTC e estado dos incrementais), marts = **ouro**
(tradução para o negócio, em Brasília). Todo mart lê da prata (ou de outro mart), e a CI
confere isso com `scripts/checar_camadas.py`.

```
 BRONZE (staging, views)            PRATA (intermediate, UTC)                 OURO (marts, BRT)
raw.transactions ─> stg_transactions__status_events ─┬─> int_transactions ─────────────> fct_transactions ──────┐
                                                     ├─> int_transaction_status_history ─> fct_transaction_status_history
                                                     └─> int_reference_clock ──────────> rpt_reference_dates   │
raw.settlements ──> stg_settlements ─┬─> stg_settlement_transactions ─> (int_transactions)                     │
                                     └─────────────> int_settlements ──────────────────> fct_settlements ──────┼─> merchant_summary
raw.merchants ────> stg_merchants ─────────────────> int_merchants ────────────────────> dim_merchants ────────┘
                    metricflow_time_spine (utils)
semantic/ (MetricFlow) sobre fct_transactions, fct_settlements, dim_merchants, rpt_reference_dates
```

| Camada | Modelo | Grão | Materialização |
|---|---|---|---|
| bronze | `stg_transactions__status_events` | uma entrega de evento de status (igual à fonte) | view |
| bronze | `stg_settlements` | um repasse | view |
| bronze | `stg_settlement_transactions` | um par (repasse, transação) | view |
| bronze | `stg_merchants` | um merchant | view |
| prata | `int_transactions` | uma transação, estado atual em UTC (estado do incremental) | **incremental** |
| prata | `int_transaction_status_history` | um intervalo de status por transação, em UTC (estado do incremental) | **incremental** |
| prata | `int_settlements` | um repasse, em UTC e centavos | view |
| prata | `int_merchants` | um merchant, estado atual | view |
| prata | `int_reference_clock` | uma linha: o "agora" em UTC | view |
| ouro | `fct_transactions` | uma transação, estado atual, sem teste, datas em Brasília | **incremental** |
| ouro | `fct_transaction_status_history` | um intervalo de status por transação (`valid_from_brt`, `valid_to_brt`) | **incremental** |
| ouro | `fct_settlements` | um repasse | table |
| ouro | `dim_merchants` | um merchant, estado atual | table |
| ouro | `merchant_summary` | um merchant, histórico completo (lê os fatos) | table |
| ouro | `rpt_reference_dates` | uma linha (o "agora" oficial e os períodos) | table |

Convenções: valores em centavos inteiros são a fonte da verdade, e reais ficam em
`DECIMAL(18,2)`. Colunas `*_utc` vêm da fonte e ficam no bronze e na prata; nenhum mart tem `*_utc`, todos mostram `*_brt`, no horário de Brasília ([ADR-0015](docs/adr/0015-intermediate-utc-e-marts-em-brasilia.md)). Colunas
`_` são técnicas.

Estilo de código: segue o [academy-dbt](https://github.com/leonardoilha-indicium/academy-dbt)
(CTEs com vírgula à esquerda, uma CTE por `ref`/`source`, `final` no fim, joins sem alias
curto, um `.yml` por modelo, `data_tests`). Detalhes e exceções no
[ADR-0002](docs/adr/0002-codestyle-academy-dbt.md). A CI roda `dbt build` e a prova da
invariante em cada PR ([ADR-0009](docs/adr/0009-ci-com-prova-da-invariante.md)).

---

## Parte 2 — Refatoração seletiva

### Os 3 problemas escolhidos

1. **Grão errado / versão de status escolhida ao acaso** (diagnóstico 1). O mesmo lote dá
   R$ 612 mil ou R$ 530 mil de "receita" dependendo da ordem física das linhas. É a causa
   direta de "os números nunca batem".
2. **Fan-out da taxa do repasse** (diagnóstico 2). A receita de taxas aparece 2,93 vezes
   maior. É a receita da própria FinLend.
3. **Fuso horário** (diagnóstico 3). 20,9% das transações caem no dia errado, e o pedido do
   produto é justamente "receita do dia".

**Por que esses e não outros.** Usei dois critérios: quanto o problema distorce um número
que alguém usa para decidir, e se outros problemas dependem dele. Os três mudam números
publicados, e de forma silenciosa: nada quebra, o número só sai errado. Também são a base de
todo o resto: a camada semântica (Parte 3) e o incremental (Parte 4) só fazem sentido sobre
um fato com grão correto, taxas sem duplicação e dias em Brasília.

A definição de receita (diagnóstico 4) e a taxa de chargeback (diagnóstico 5) acabaram
corrigidas junto, porque saem do mesmo fato. O custo (diagnóstico 6) é grave, mas é de
outra natureza: o dinheiro gasto não engana ninguém e se resolve com o incremental. Os
demais itens são higiene e entraram onde foi barato (`loaded_at`, staging de merchants,
DECIMAL, testes).

### Testes

- **Genéricos:** `unique` e `not_null` em todas as chaves; `accepted_values` em `status` e
  `payment_method`; `relationships` fato → dimensão e fato → repasse; dois testes genéricos
  próprios: `non_negative` e `not_before` (ordem temporal, por exemplo estorno não pode ser
  antes da captura).
- **Singulares** (regras de negócio, em `tests/`):
  - `assert_current_status_follows_event_time`: o status atual é o do último evento por
    `updated_at`, nunca o da última linha que chegou. Recalcula o estado por outro caminho
    (`ROW_NUMBER`) e compara transação a transação. Também detecta perda ou duplicação de
    transações depois de uma carga incremental. **Este é o teste que considero mais crítico.**
  - `assert_fees_not_fanned_out`: a soma das taxas é igual na fonte, no fato e no resumo por
    merchant.
  - `assert_settled_transactions_were_captured`: repasse só cobre transação capturada.
  - `assert_settlement_amounts_balance`: bruto − taxa = líquido em todo repasse.
  - `assert_net_tpv_identity`: líquido = capturado − estornado, por merchant.
- **Freshness** na fonte (`_ingested_at`): aviso com 1 hora sem dados de transação, erro com
  6 horas.

---

## Parte 3 — Camada semântica

Está em [`SEMANTIC_NOTES.md`](SEMANTIC_NOTES.md): modelo, as 5 perguntas com comando, SQL e
resultado, armadilhas e lacunas. Resumo dos resultados sobre o lote 1 (agora = 20/11/2026
11:49 em Brasília):

| Pergunta | Resposta |
|---|---|
| 1. Volume Pix do M002 no último mês (outubro) | 24 transações, R$ 2.120,53 |
| 2. Chargeback > 2% no trimestre | M017 Hortifruti Verde (2,91%) e M011 Eletro Mais (2,88%) |
| 3. Taxas na última semana (09 a 15/11) | R$ 537,80 em 124 repasses |
| 4. Estornos hoje até agora | 3 (provisório; chega a 5 depois do lote 2) |
| 5. Clientes únicos no trimestre | 1.483 no total; de 75 a 116 por merchant (não somar) |

Os YAMLs de cada modelo (um `.yml` por modelo, ao lado do `.sql`) trazem descrições e `meta` (`grain`, `timezone`,
`primary_time_dimension`, `llm_hint`, `pii`) pensados para o LLM escolher a coluna e o
filtro certos.

---

## Parte 4 — Near real time

### Estratégia

O estado fica em `int_transactions` (UTC), que é `incremental` com `unique_key =
transaction_id`. A estratégia é `delete+insert` no DuckDB e `merge` no BigQuery; as duas fazem
a mesma coisa para substituição de linha inteira. `fct_transactions` também é incremental, mas
só traduz para Brasília as linhas da int que mudaram desde a última execução
([ADR-0015](docs/adr/0015-intermediate-utc-e-marts-em-brasilia.md)).

A ideia central: **o estado de uma transação é uma dobra dos seus eventos com agregações
associativas e idempotentes**.

| Coluna | Agregação |
|---|---|
| merchant, cliente, valor, `created_at`, metadata | `min()` (são imutáveis) |
| `current_status` | `arg_max(status, (updated_at, precedência))` |
| `captured_at`, `refunded_at`, ... | `min(updated_at)` filtrado por status |
| `_last_ingested_at` | `max(_ingested_at)` |

- **Associativas:** dobrar (estado salvo + eventos novos) dá o mesmo resultado que dobrar
  todos os eventos desde o começo. Por isso o incremental é igual ao full refresh **por
  construção**, e não por sorte da janela.
- **Idempotentes:** reler um evento não muda nada. Reentregas do ingestor e sobreposição de
  janela são inofensivas.

O modelo usa o mesmo código nos dois modos. No full refresh, o "estado salvo" é vazio.

### Janela de reprocessamento

A janela é sobre **`_ingested_at`**, não sobre `created_at`. Cada execução:

1. Lê os eventos com `_ingested_at > max(_last_ingested_at) − 3h`.
2. Marca como afetadas as transações com evento novo **e** as que ganharam repasse novo
   (`stg_settlement_transactions._ingested_at > max(_settlement_ingested_at) − 3h`).
3. Lê o estado salvo dessas transações, combina com os eventos novos e regrava.
4. Busca o repasse na ponte inteira, porque o repasse pode chegar **antes** da transação.

As 3 horas de margem (`var('incremental_lookback_hours')`) cobrem commits do ingestor fora de
ordem. Como as agregações são idempotentes, a margem só custa leitura e nunca muda o
resultado.

**Como isso trata cada caso do lote 2:**

| Caso do lote 2 | Quantidade | Como é tratado |
|---|---|---|
| Transações novas | 328 | eventos novos pela marca d'água |
| Mudança de status em transação antiga (captura → estorno ou chargeback) | 22 transações | estado salvo + evento novo; `arg_max` por `updated_at` |
| Linhas atrasadas (`created_at` de dias antes) | 63 linhas | entram porque o `_ingested_at` é novo. Uma janela de 3 dias em `created_at` perderia 29 transações; uma de 7 dias, 10 |
| Repasses de transações que já existiam | 88 transações só com repasse novo | entram pela marca d'água de repasses |
| Repasse que chegou antes da transação (lote 1) | 17 | busca na ponte inteira quando a transação chega |
| Nome de merchant alterado | 3 merchants | o nome não fica no fato; `dim_merchants` é `table` |

O último item foi uma decisão de modelagem a favor da invariante. Com `trade_name`
desnormalizado no fato, 1.141 linhas antigas ficariam com o nome velho no incremental e
diferentes do full refresh.

### Prova da invariante

```bash
python scripts/provar_invariante.py
```

O script monta três bancos independentes: (A) lote 1 → build → lote 2 → build incremental
→ build de novo sem dados novos; (B) lote 1 + lote 2 → `build --full-refresh`; (C) o cenário
de produção do [ADR-0018](docs/adr/0018-orquestracao-dbt-cloud-e-slo.md): lote 1 → build →
lote 2 → execução de 15 min com limite de partições → execução diária. Depois compara a
intermediate e as cinco tabelas de marts linha a linha (`EXCEPT ALL` nos dois sentidos), A e C
contra B. Saída real (trecho de A):

```
  intermediate.int_transactions      A=  8058  B=  8058  só_A=   0  só_B=   0  OK
  marts.fct_transactions             A=  8058  B=  8058  só_A=   0  só_B=   0  OK
  marts.fct_settlements              A=  3023  B=  3023  só_A=   0  só_B=   0  OK
  marts.dim_merchants                A=    20  B=    20  só_A=   0  só_B=   0  OK
  marts.merchant_summary             A=    20  B=    20  só_A=   0  só_B=   0  OK
  marts.fct_transaction_status_history A= 16332  B= 16332  só_A=   0  só_B=   0  OK

fct_transactions: 7743 linhas após lote 1 -> 8058 após lote 2
Transações tocadas pelo lote 2 (novas, alteradas ou com repasse novo): 426
Segunda execução sem dados novos idêntica à anterior: True

INVARIANTE OK
```

No cenário C as 6 tabelas também batem com B. Na simulação o limite é de 10 dias (nenhuma
transação do lote 2 com mais de 35 dias recebe mudança): a execução de 15 min adia 89
transações e a diária as aplica.

Os testes do `dbt build` rodam nos três bancos, incluindo o teste de status recalculado. O
script sai com código 1 se houver diferença, então serve como etapa de CI.

### Como ficaria no BigQuery

```sql
-- raw (gerido pelo ingestor)
raw.transactions   PARTITION BY DATE(_ingested_at)  CLUSTER BY transaction_id
raw.settlements    PARTITION BY DATE(_ingested_at)

-- intermediate
int_transactions   CLUSTER BY transaction_id

-- marts
fct_transactions   PARTITION BY created_date_brt    CLUSTER BY merchant_id, payment_method, current_status
fct_settlements    PARTITION BY settlement_date     CLUSTER BY merchant_id
```

Esses configs já estão nos modelos, condicionados a `target.type == 'bigquery'`. Além disso,
**o mesmo código compila para os dois bancos**: cada diferença de dialeto é uma macro com
`adapter.dispatch` (tabela completa no [ADR-0013](docs/adr/0013-escopo-de-compatibilidade-com-bigquery.md)).
As principais: `DATETIME(ts, 'America/Sao_Paulo')` no lugar de `AT TIME ZONE` (`to_business_tz`),
`TIMESTAMP_SUB(ts, INTERVAL 3 HOUR)` na marca d'água (`subtract_hours`),
`ARRAY_AGG(status ORDER BY updated_at DESC, rank DESC LIMIT 1)[SAFE_OFFSET(0)]` no lugar de
`arg_max` (`arg_max_by`), `CROSS JOIN UNNEST` na ponte e `NUMERIC` no lugar de `DECIMAL(18,2)`.

**Pegadinha que muda número sem dar erro:** no BigQuery, `DATE_TRUNC(d, WEEK)` começa a semana
no **domingo**. A macro `period_start` usa `WEEK(MONDAY)`; com a tradução literal, a "última
semana" do lote 1 viraria 08 a 14/11 em vez de 09 a 15/11, e a pergunta 3 daria outro valor.

Como não há BigQuery no desafio, `scripts/validar_bigquery.py` compila o projeto para o
adaptador bigquery sem conexão e confere o SQL gerado (parser do sqlglot no dialeto BigQuery e
lista de funções só do DuckDB). Roda na CI. É validação de sintaxe, não de execução.

**Quanto cada execução escanearia.** O lote 1 é pequeno demais para medir, então estimo com
um cenário ilustrativo de **1 milhão de transações por dia** (cerca de 2 eventos por
transação, ~250 bytes por linha raw, 6 meses de histórico):

| Leitura numa execução de 15 min | Legado (rebuild) | Incremental |
|---|---|---|
| raw.transactions | histórico inteiro: ~90 GB | partição de hoje (e ontem pela margem de 3h): ≤ 1 GB, menos com clustering |
| raw.settlements | tabela inteira, em cross join com transações | só repasses novos + busca por `transaction_id` |
| fct_transactions (estado salvo e MERGE) | reescrita inteira | só as partições das transações afetadas (ver abaixo) |
| **Total por dia (96 execuções)** | **~8,6 TB** | **dezenas de GB** |

O ponto que exige cuidado é o MERGE no destino: uma transação de 3 meses atrás que sofre
chargeback hoje está numa partição antiga. Proposta: limitar a execução de 15 minutos com
`incremental_predicates` às partições dos últimos 35 dias e deixar uma execução diária (às
3h) sem esse limite. Ela usa o mesmo modelo incremental, não um full refresh, e pega as
mudanças de status em transações mais antigas. Como o modelo é idempotente, a execução
diária reaplica tudo com segurança.

### Uma linha que chega depois da janela

A janela é sobre `_ingested_at`, então uma linha **atrasada no negócio** (com `created_at` ou
`updated_at` antigos) **não fica de fora**: ela chega com `_ingested_at` novo e entra na
próxima execução. Foi o caso das 63 linhas atrasadas do lote 2.

O único jeito de perder um dado é ele chegar com `_ingested_at` **anterior** à marca d'água
menos 3 horas. Isso acontece, por exemplo, num backfill que grava o horário original ou num
commit do ingestor que demora mais de 3 horas para ficar visível. Nesse caso a linha fica
fora até o próximo full refresh. Duas proteções:

1. O teste `assert_current_status_follows_event_time` recalcula o status a partir de todo o
   raw e falha se o fato divergir.
2. **Reconciliação diária** ([ADR-0016](docs/adr/0016-reconciliacao-diaria-do-incremental.md)):
   dois testes com a tag `reconciliation` recalculam o estado inteiro (status, momentos,
   repasse e histórico) direto da fonte e comparam com o que o incremental salvou.
   `scripts/reconciliar.py` roda esses testes e, se algum acusar, faz o full refresh só da
   cadeia afetada. `scripts/demonstrar_reconciliacao.py` prova o ciclo: um estorno gravado
   com `_ingested_at` 5h antes da marca d'água fica fora do incremental, é acusado e é
   corrigido. Custo estimado no BigQuery: ~66 GB e ~US$ 0,40 por dia no cenário abaixo ⚠️.

Com a proposta de `incremental_predicates`, outro caso é a mudança de status em transação
com mais de 35 dias: ela espera até a execução diária, com no máximo 24 horas de atraso.

### Impacto na pergunta 4

Detalhado em [`SEMANTIC_NOTES.md`](SEMANTIC_NOTES.md#pergunta-4-durante-o-dia-impacto-da-parte-4).
Resumo: o número de "estornos de hoje" só cresce ao longo do dia. A defasagem típica é de 15
minutos de agendamento mais 16 a 29 minutos de atraso do ingestor (mediana e p95), e há uma
cauda de dias (o 20/11 foi de 3 para 5 estornos). O agente deve responder com "dados até
HH:MM", tirado de `reference__as_of_brt`, e avisar que os últimos ~45 minutos podem estar
incompletos.

---

## Parte 5 — Decisões

As decisões abaixo estão detalhadas em [ADRs](docs/adr/README.md) (contexto, alternativas
descartadas, critério de sucesso, definition of done e plano de execução). O
[mapa de decisões](docs/roadmap_decisoes.md) mostra, etapa por etapa, o que foi escolhido, o
que foi descartado e o que ainda precisa ser decidido.

### Processo

1. **Ler os dados antes do código.** Antes de abrir o legado, perfilei os parquets:
   distribuição de versões por transação, sequências de status, reentregas, ordem de
   chegada contra ordem do evento, cobertura de repasses e o que o lote 2 muda. Foi aí que
   apareceram as armadilhas que não estão no enunciado: 156 reentregas, 212 transações com
   eventos fora de ordem, 17 repasses que chegam antes da transação e 3 merchants
   renomeados.
2. **Rodar o legado e medir.** Adaptei o legado ao DuckDB só no dialeto, para cada problema
   do diagnóstico ter um número em vez de uma opinião. A prova mais forte veio daí: o mesmo
   dado dá dois totais diferentes.
3. **Priorizar pelo que muda número publicado**, depois pelo que bloqueia as Partes 3 e 4.
   Custo e higiene vieram por último.
4. **Desenhar o fato pensando no incremental desde o início.** Escolhi agregações
   associativas antes de escrever o primeiro modelo, porque é isso que torna a Parte 4
   demonstrável e não só testada.
5. **Camada semântica por último**, conferindo cada resposta com SQL independente sobre o
   raw.

### Decisões sobre ambiguidades

| Ambiguidade | Decisão | Por quê |
|---|---|---|
| Qual é o status atual | O do maior `updated_at`; empate pela precedência authorized < captured/failed < refunded < chargeback | `_ingested_at` está fora de ordem em 212 casos |
| Transações de teste | Excluídas do fato | São IDs separados, nunca misturados com status reais |
| O que é "volume" / "transacionou" | Transação capturada alguma vez (inclui as depois estornadas) | Uma venda que aconteceu e depois foi estornada aconteceu. Falha e autorização pendente não são venda |
| O que é "receita" / "faturamento" da FinLend | Taxas dos repasses (`fee_amount`) | O enunciado diz que a taxa é "retida pela FinLend". O antigo `revenue_impact` é TPV e virou `net_tpv` |
| Quando a taxa é reconhecida | Na `settlement_date`, pago ou não (`is_paid` permite filtrar) | É quando a taxa é retida; `paid_at` é o pagamento ao merchant |
| Fuso da `settlement_date` | Já é data de negócio (Brasília) | É `DATE`, não `TIMESTAMP`, e repasse é um conceito de dia útil local |
| Estorno parcial | Tratado como integral | A fonte não traz valor de estorno |
| Período da taxa de chargeback | Duas métricas: coorte (`chargeback_rate`) e evento (`chargeback_rate_by_event`); o agente mostra as duas e pergunta a regra | No trimestre, 2 merchants passam de 2% por coorte e 6 por evento; a regra oficial é de Risco/produto ([ADR-0017](docs/adr/0017-chargeback-duas-regras-e-agente-pergunta.md)) |
| "Último mês" / "última semana" / "este trimestre" | Mês-calendário anterior; semana anterior de segunda a domingo; trimestre até hoje. O agente cita a leitura e a alternativa | Padrão de relatório financeiro. Os resultados alternativos estão no SEMANTIC_NOTES |
| "Hoje" / "agora" | Maior `_ingested_at`, em Brasília | Dado pelo enunciado; materializado em `rpt_reference_dates` |
| Repasse reenviado | Dedup por `settlement_id`, fica a entrega mais recente | Não acontece nos lotes, mas evita fan-out se `paid_at` vier por reenvio |
| Taxa devolvida em estorno após repasse | Receita sem desconto; taxa em risco como estimativa separada (R$ 662,91 no lote 1) e pergunta ao financeiro ([ADR-0014](docs/adr/0014-taxa-em-risco-e-repasse-de-venda-estornada.md)) | Não há dado para decidir; descontar afirmaria uma regra desconhecida |
| Venda desfeita antes do repasse e repassada mesmo assim | Flag + teste de aviso (115 casos, R$ 9.089,78) | Pode ser pagamento a mais ou compensação fora dos dados; o modelo acusa, não corrige |
| Histórico de nome do merchant | SCD 1 (nome atual) | A fonte não tem histórico; SCD 2 por snapshot fica como próximo passo |

### Uso de IA

Usei o Claude (Anthropic) como par de programação durante todo o desafio. Divisão do
trabalho, sem exagerar nenhum dos lados:

- **A IA executou:** perfilou os dados, escreveu a primeira versão dos modelos, testes, YAMLs,
  scripts e documentos, e rodou as verificações (build, prova da invariante, validação
  BigQuery) a cada mudança.
- **Eu conduzi as decisões:** discuti cada decisão estrutural uma a uma, sempre pedindo os
  números reais dos dados antes de aceitar, e mudei o rumo do projeto em vários pontos. Cada
  mudança de rumo virou um ADR em [`docs/adr/`](docs/adr/README.md). Nenhum número entrou nos
  documentos sem ser recalculado por uma consulta independente.

**Decisões que mudaram por intervenção minha**

| Ponto | Primeira versão | O que eu propus | Por quê | ADR |
|---|---|---|---|---|
| Colunas UTC no fato | `fct_transactions` com 40 colunas, `*_utc` e `*_brt` lado a lado | Estado em UTC numa camada intermediate; o fato só com Brasília (34 colunas) | Quem consulta o fato fora da camada semântica não pode cortar o dia em UTC (1.460 de 6.973 vendas cairiam no dia errado) | [0015](docs/adr/0015-intermediate-utc-e-marts-em-brasilia.md) |
| Linha que chega fora da janela do incremental | Full refresh semanal às cegas | Teste de reconciliação diário + full refresh só da cadeia afetada, e só quando acusar | Corrige em até 24h em vez de 7 dias e só paga o rebuild quando há erro (~US$ 12/mês de teste ⚠️) | [0016](docs/adr/0016-reconciliacao-diaria-do-incremental.md) |
| Taxa de chargeback | Só por coorte | O agente mostra coorte e evento lado a lado e pergunta qual regra a pessoa quer | No trimestre, 2 merchants passam de 2% por coorte e 6 por evento; a regra é de Risco/produto, não do modelo | [0017](docs/adr/0017-chargeback-duas-regras-e-agente-pergunta.md) |
| Cadência e SLO | SLO único; discussão sobre rodar mais vezes | Medir o ganho antes: 15 → 10 min dá só −3,9 min de p95 para +50% de execuções; manter 15 min e separar o SLO do dbt do SLO do ingestor | O atraso dominante é o do ingestor (p95 29 min) | [0018](docs/adr/0018-orquestracao-dbt-cloud-e-slo.md) |
| Limite do MERGE | 35 dias sem justificativa escrita | Questionei por que não 30 | Medido: com 30 dias, 403 repasses de crédito (D+30, chegam com 31 dias) esperariam o diário; com 35, nenhum | [0018](docs/adr/0018-orquestracao-dbt-cloud-e-slo.md) |
| Ferramenta de orquestração | dbt Cloud ou Airflow em aberto | dbt Cloud, com os jobs como código | Domino o dbt e consigo sustentar a operação; jobs revisados por PR | [0018](docs/adr/0018-orquestracao-dbt-cloud-e-slo.md) |
| Dialeto | Recomendação de manter só DuckDB | Mesmo código para DuckDB e BigQuery, com macros e validação na CI | A produção é BigQuery; a semana de domingo do BigQuery mudaria a pergunta 3 sem erro | [0013](docs/adr/0013-escopo-de-compatibilidade-com-bigquery.md) |
| Estilo de código | Estilo próprio da primeira versão | Adotar o estilo do [academy-dbt](https://github.com/leonardoilha-indicium/academy-dbt), só formatação e estrutura, sem prefixos de tipo nas colunas (`vl_`, `nk_`) | Padrão que já uso; prefixos renomeariam todas as colunas e as métricas sem ganho para o desafio | [0002](docs/adr/0002-codestyle-academy-dbt.md), [0011](docs/adr/0011-prefixos-de-coluna.md) |
| Histórico de status | Só o estado atual | Fato de intervalos `valid_from` / `valid_to` | Responder "quanto tempo ficou autorizada" sem reprocessar o raw | [0012](docs/adr/0012-historico-de-status-com-valid-from-valid-to.md) |
| Taxa devolvida no estorno | Pergunta em aberto no README | Medir a exposição (taxa em risco) e marcar repasse de venda já desfeita | R$ 662,91 em risco e 115 vendas desfeitas repassadas; o financeiro precisa ver o número | [0014](docs/adr/0014-taxa-em-risco-e-repasse-de-venda-estornada.md) |

**Respostas da IA que estavam erradas e foram corrigidas**

1. **"`amount_cents / 100` é divisão inteira."** É o diagnóstico mais comum para esse código,
   e é falso: no BigQuery e no DuckDB, `/` entre inteiros devolve FLOAT64. O problema real é
   dinheiro em ponto flutuante, que é menos grave. Rebaixado de crítico para baixo.
2. **Dedup pela última linha que chegou.** A primeira proposta foi `ROW_NUMBER() ... ORDER BY
   _ingested_at DESC`, que erra o status de 212 transações. Passou para `updated_at`, com
   teste singular.
3. **Janela incremental em `created_at`.** Medido no lote 2, uma janela de 3 dias perderia 43
   transações e uma de 7 dias, 12. A janela é sobre `_ingested_at`. (A primeira versão do
   ADR-0006 trazia 29 e 10; a recontagem está no ADR-0016.)
4. **Filtro de métrica no MetricFlow.** `--where "{{ Metric('chargeback_rate', ...) }} > 0.02"`
   rodou sem erro e devolveu um merchant errado, porque calcula a métrica sobre toda a
   história. Só apareceu na conferência com SQL independente (armadilha 6 do SEMANTIC_NOTES).
5. **Nome do merchant no fato.** Desnormalizar `trade_name` quebraria a invariante da Parte 4
   (1.141 linhas divergentes). O nome ficou na dimensão.
6. **Config de partição.** O `partition_by` no formato BigQuery era recusado pelo dbt-duckdb.
   Condicionado ao adaptador.
7. **MERGE limitado sem filtrar a origem.** Limitar o destino aos últimos 35 dias sem filtrar a
   origem faria o MERGE inserir de novo as vendas antigas (duplicadas). Pego ao escrever o
   cenário de produção na prova da invariante, que hoje cobre esse caso.
8. **Job de 15 min sem o relógio.** A primeira seleção do job (`int_transactions+`) deixava
   `rpt_reference_dates` de fora: o "agora" do agente ficaria parado até a execução diária.
   O job passou a rodar o DAG inteiro, menos o time spine e os testes `full_scan`.
9. **Leitura da int no BigQuery.** A primeira estimativa dizia que a int era lida só pelas
   transações afetadas; na verdade o fato filtra a int por `_ingested_at`, que não é coluna de
   partição. Registrado como ponto de atenção no ADR-0018.

### O que faria com mais tempo (em ordem)

1. **Alinhar definições com negócio e financeiro:** receita de taxas (reconhecimento,
   devolução em estorno), taxa de chargeback oficial (coorte ou evento), "volume". São as
   decisões que mais mudam número e hoje são suposições minhas.
2. **CI:** `dbt build` + `provar_invariante.py` em cada PR, com o slim CI do dbt
   (`state:modified+`).
3. **Orquestração** na dbt Cloud (jobs de 15 min, diário e correção, já desenhados no ADR-0018),
   com freshness como gate e alerta (esboço na Parte 6).
4. **Snapshot de merchants (SCD 2)** e testes de anomalia de volume (queda de TPV por
   merchant, pico de chargeback).
5. **Expor a camada semântica ao agente** via API ou MCP, com saved queries e um conjunto de
   avaliação pergunta → consulta esperada.
6. **Taxa por transação** (ou tabela de MDR) para receita por meio de pagamento e receita
   estimada do dia.
7. **Observabilidade de custo:** labels por modelo no BigQuery e painel de bytes escaneados
   por execução.

---

## Parte 6 (extra) — Por que a conta do BigQuery triplicou

Olhando só o código legado, em ordem de impacto provável:

1. **Rebuild completo do `revenue_report` a cada execução.** O custo é proporcional ao
   histórico inteiro e cresce todo mês, mesmo que o volume diário fique estável. Se alguém
   passou a rodar com mais frequência para atender a "receita do dia", o custo multiplica
   pelo número de execuções. É a explicação mais provável para triplicar em um trimestre.
2. **Join `IN UNNEST` sem igualdade.** Sem chave de igualdade não há hash join: cada
   transação é comparada com cada repasse. O custo em slots cresce de forma quadrática
   (transações × repasses). Em on-demand, os bytes são os mesmos, mas a query fica lenta e
   compete por slots; em capacity/editions, isso vira custo direto.
3. **`stg_transactions` como view sem filtro e `SELECT *`.** Cada leitura do staging relê o
   raw inteiro, incluindo `metadata` (JSON, a coluna mais larga). O `merchant_summary` lê o
   `revenue_report` inteiro.
4. **Sem clustering e com partição em data UTC.** Consultas por merchant leem todas as
   partições do período.
5. **Analistas consultando direto.** "Os números nunca batem" costuma levar a consultas
   ad hoc sobre o raw para conferir, que é a tabela mais cara.

**Soluções** (1 a 4 implementadas, 5 parcialmente):

- Fato incremental com marca d'água em `_ingested_at` e MERGE só nas transações afetadas
  (Parte 4).
- Ponte `stg_settlement_transactions` com join por igualdade em `transaction_id`, e taxas
  lidas de `fct_settlements` sem join com transações.
- Staging com colunas explícitas (o JSON vira 3 colunas tipadas) e partição e cluster no raw
  por `_ingested_at` e `transaction_id`.
- Fato particionado por `created_date_brt` e clusterizado por `merchant_id`,
  `payment_method` e `current_status`, que são os filtros das perguntas da Parte 3.
- Camada semântica como interface do agente e dos analistas, evitando SQL livre sobre o raw.
- Ainda a fazer: `require_partition_filter = true` no raw, cotas por usuário e labels de
  custo por modelo.

**Orquestração na dbt Cloud** ([ADR-0018](docs/adr/0018-orquestracao-dbt-cloud-e-slo.md); jobs como código em [`orchestration/dbt_cloud/jobs.yml`](orchestration/dbt_cloud/jobs.yml), desenho em [`orchestration/README.md`](orchestration/README.md)):

- **Job "15 min"** (`*/15 * * * *`): `dbt source freshness` (raw parado → alerta e não segue);
  depois `dbt build --exclude tag:full_scan metricflow_time_spine --vars '{limit_merge_days:
  35}'` (todo o DAG, inclusive o relógio `rpt_reference_dates`). O MERGE do fato só toca as partições dos últimos 35 dias: o crédito
  repassa em D+30 e o vínculo chega com 30 ou 31 dias (com 30 dias, 403 repasses esperariam o
  diário; com 35, nenhum).
- **Job "Diário 3h"**: `dbt build --vars '{incremental_lookback_hours: 27,
  reconciliation_severity: error}'`, sem limite de partições e com todos os testes. Relê o que
  a execução de 15 min adiou.
- **Job "Correção"**, encadeado quando o diário termina com erro: full refresh de
  `int_transactions+` e `int_transaction_status_history+` e reconciliação de novo (o
  equivalente local é `scripts/reconciliar.py`).

A dbt Cloud não roda dois jobs do mesmo ambiente ao mesmo tempo, o que serve de lock.

**SLO** (medido por `scripts/medir_slo.py`): execução de 15 min ≤ 15 min e defasagem raw → fato
≤ 15 min, ambos em 95%; ponta a ponta (evento → agente) ≤ 45 min em 95%, hoje 40,5 min. O
ingestor sozinho tem p95 de 29 min, por isso rodar o dbt a cada 10 min ganharia só 3,9 min de
p95 para 50% mais execuções; a meta de 30 min ponta a ponta depende do ingestor.
