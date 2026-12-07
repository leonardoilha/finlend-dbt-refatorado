# FinLend — projeto dbt refatorado

Solução do teste técnico de Analytics Engineer Pleno. O legado do enunciado está em
[`legacy/`](legacy/). Este README traz as decisões; o detalhe de cada uma está nos
[ADRs](docs/adr/README.md).

| Parte | Onde |
|---|---|
| 1. Diagnóstico | [`docs/diagnostico.md`](docs/diagnostico.md) |
| 2. Refatoração + testes | `models/`, `tests/` e a [seção abaixo](#parte-2--refatoração-seletiva) |
| 3. Camada semântica | [`semantic/`](semantic/), [`SEMANTIC_NOTES.md`](SEMANTIC_NOTES.md), [`resultados/`](resultados/) |
| 4. Incremental | [`int_transactions`](models/intermediate/int_transactions.sql), [`fct_transactions`](models/marts/fct_transactions.sql), [`scripts/provar_invariante.py`](scripts/provar_invariante.py) e a [seção abaixo](#parte-4--near-real-time) |
| 5. Decisões | [seção abaixo](#parte-5--decisões) e [ADRs](docs/adr/README.md) |
| 6. Extra: custo | [seção abaixo](#parte-6-extra--custo-do-bigquery) |

## O que muda nos números (lote 1)

| Indicador | Legado | Refatorado |
|---|---|---|
| Receita de taxas da FinLend | R$ 29.534 (taxa do repasse repetida em cada transação) | R$ 10.070 (o legado mostra 2,93x) |
| TPV líquido | R$ 612 mil ou R$ 530 mil, conforme a ordem física das linhas | R$ 571 mil, determinístico |
| Chargebacks | 0 na execução padrão (M017 aparece com 0%) | 85 (M017 com 4,8%) |
| Vendas no dia de Brasília | 1.460 de 6.973 (20,9%) caem no dia seguinte (corte em UTC) | todas no dia local |

Além disso, o modelo expõe 115 vendas estornadas antes do repasse e repassadas mesmo assim
(R$ 9.089,78), um sinal para o financeiro conciliar
([ADR-0014](docs/adr/0014-taxa-em-risco-e-repasse-de-venda-estornada.md)).

## Como rodar

```bash
python -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt
export DBT_PROFILES_DIR=.

python scripts/carregar_lote.py 1        # lote 1 no schema raw (finlend.duckdb)
dbt build                                # 16 modelos + 132 testes, 2 avisos esperados
./scripts/perguntas_semanticas.sh        # Parte 3: as 5 perguntas no MetricFlow -> resultados/
python scripts/provar_invariante.py      # Parte 4: incremental == full refresh (sai 1 se diferente)
python scripts/demonstrar_reconciliacao.py  # Parte 4: linha fora da janela é acusada e corrigida
```

Testado com dbt-core 1.12.8, dbt-duckdb 1.11.1, dbt-metricflow 0.16.0 e DuckDB 2.0. Os dois
avisos do build são intencionais: 17 transações aparecem em repasses do lote 1 mas só chegam
no lote 2 (atraso do ingestor), e as 115 vendas estornadas e repassadas citadas acima.

## Arquitetura

```
raw.transactions ─> stg_transactions__status_events ─┬─> int_transactions ─────────────> fct_transactions ──────┐
                                                     ├─> int_transaction_status_history ─> fct_transaction_status_history
                                                     └─> int_reference_clock ──────────> rpt_reference_dates   │
raw.settlements ──> stg_settlements ─┬─> stg_settlement_transactions ─> (int_transactions)                     │
                                     └─────────────> int_settlements ──────────────────> fct_settlements ──────┼─> merchant_summary
raw.merchants ────> stg_merchants ─────────────────> int_merchants ────────────────────> dim_merchants ────────┘
semantic/ (MetricFlow) sobre fct_transactions, fct_settlements, dim_merchants, rpt_reference_dates
```

Staging é 1:1 com a fonte (views). A intermediate guarda as entidades em UTC e o estado dos
incrementais. Os marts traduzem para o negócio, com datas em Brasília (`*_brt`) e nenhuma
coluna UTC ([ADR-0015](docs/adr/0015-intermediate-utc-e-marts-em-brasilia.md)). Todo mart
lê da intermediate, e a CI confere isso com `scripts/checar_camadas.py`
([ADR-0019](docs/adr/0019-arquitetura-medalhao.md)).

| Modelo | Grão | Materialização |
|---|---|---|
| `stg_transactions__status_events` | uma entrega de evento de status (igual à fonte) | view |
| `stg_settlement_transactions` | um par (repasse, transação) | view |
| `int_transactions` | uma transação, estado atual em UTC | **incremental** |
| `int_transaction_status_history` | um intervalo de status por transação, em UTC | **incremental** |
| `fct_transactions` | uma transação, estado atual, sem teste, datas em Brasília | **incremental** |
| `fct_transaction_status_history` | um intervalo de status por transação | **incremental** |
| `fct_settlements` | um repasse (única fonte de taxas) | table |
| `dim_merchants` | um merchant, estado atual | table |
| `merchant_summary` | um merchant, histórico completo | table |
| `rpt_reference_dates` | uma linha: o "agora" oficial e os limites de período | table |

O grão de todos os modelos, inclusive os de staging e intermediate omitidos aqui, está na
descrição do `.yml` de cada um. Valores em centavos inteiros são a fonte da verdade; reais
ficam em `DECIMAL(18,2)`. Estilo de código do
[academy-dbt](https://github.com/leonardoilha-indicium/academy-dbt)
([ADR-0002](docs/adr/0002-codestyle-academy-dbt.md)). A CI roda `dbt build`, a prova da
invariante e a validação de sintaxe BigQuery em cada PR.

---

## Parte 2 — Refatoração seletiva

### Os 3 problemas escolhidos

1. **Grão errado: versão de status escolhida ao acaso** (diagnóstico 1). O mesmo lote dá
   R$ 612 mil ou R$ 530 mil de "receita" conforme a ordem física das linhas. É a causa
   direta de "os números nunca batem".
2. **Fan-out da taxa do repasse** (diagnóstico 2). A receita de taxas aparece 2,93 vezes
   maior. É a receita da própria FinLend.
3. **Fuso horário** (diagnóstico 3). 20,9% das vendas caem no dia errado, e o pedido do
   produto é justamente "receita do dia".

**Por que esses e não outros.** Dois critérios: quanto o problema distorce um número usado
para decidir, e se outros problemas dependem dele. Os três mudam números publicados sem
quebrar nada, e são a base das Partes 3 e 4, que só fazem sentido sobre um fato com grão
correto, taxas sem duplicação e dias em Brasília. A definição de receita (diagnóstico 4) e
a taxa de chargeback (diagnóstico 5) saíram corrigidas junto, porque vêm do mesmo fato. O
custo (diagnóstico 6) é grave, mas não engana ninguém e se resolve com o incremental da
Parte 4.

### Testes

- **Genéricos:** `unique` e `not_null` em todas as chaves; `accepted_values` em `status` e
  `payment_method`; `relationships` fato → dimensão e fato → repasse; e dois genéricos
  próprios, `non_negative` e `not_before` (estorno não pode ser antes da captura).
- **Singulares** (11, em `tests/`). O mais crítico é
  `assert_current_status_follows_event_time`: recalcula o status atual por outro caminho
  (último evento por `updated_at`, nunca a última linha que chegou) e compara transação a
  transação; também acusa perda ou duplicação depois de uma carga incremental. Os demais
  cobrem taxas sem fan-out (fonte = fato = resumo), bruto − taxa = líquido, repasse só de
  venda capturada, TPV líquido = capturado − estornado, taxa em risco e as regras do
  histórico de status (intervalos válidos, sem sobreposição, um intervalo atual).
- **Reconciliação** (4, em `tests/reconciliation/`): recalculam o estado direto da fonte e
  comparam com o que o incremental salvou (Parte 4).
- **Freshness** em `_ingested_at`: aviso com 1 hora sem dados de transação, erro com 6.

---

## Parte 3 — Camada semântica

Detalhes em [`SEMANTIC_NOTES.md`](SEMANTIC_NOTES.md): modelo, as 5 perguntas com comando,
SQL gerado e resultado, armadilhas e lacunas. Resultados sobre o lote 1 (agora = 20/11/2026
11:49 em Brasília):

| Pergunta | Resposta |
|---|---|
| 1. Volume Pix do M002 no último mês (outubro) | 24 transações, R$ 2.120,53 |
| 2. Chargeback > 2% no trimestre | 6 merchants pela regra das bandeiras (M003, M017, M020, M011, M016, M010); pela coorte das vendas do trimestre, 2 ([ADR-0020](docs/adr/0020-chargeback-regra-padrao-por-evento.md)) |
| 3. Taxas na última semana (09 a 15/11) | R$ 537,80 em 124 repasses |
| 4. Estornos hoje até agora | 3 (provisório; chega a 5 depois do lote 2) |
| 5. Clientes únicos no trimestre | 1.483 no total; de 75 a 116 por merchant (não somar) |

Os `.yml` dos modelos trazem descrições e `meta` (`grain`, `timezone`,
`primary_time_dimension`, `llm_hint`, `pii`) para o LLM escolher a coluna e o filtro certos.

---

## Parte 4 — Near real time

### Estratégia

O estado fica em `int_transactions`, incremental com `unique_key = transaction_id`:
`delete+insert` no DuckDB e `merge` no BigQuery. `fct_transactions` também é incremental e
só traduz para Brasília as linhas da intermediate que mudaram.

A ideia central: **o estado de uma transação é uma dobra dos seus eventos com agregações
associativas e idempotentes**. Campos imutáveis com `min()`, status atual com
`arg_max(status, (updated_at, precedência))`, momentos de cada status com `min(updated_at)`
filtrado e `max(_ingested_at)` como marca d'água. Dobrar (estado salvo + eventos novos) dá o
mesmo que dobrar todos os eventos desde o começo, e reler um evento não muda nada. Por isso
o incremental é igual ao full refresh **por construção**, e reentregas ou sobreposição de
janela são inofensivas.

### Janela de reprocessamento

A janela é sobre **`_ingested_at`**, não sobre `created_at`. Cada execução lê os eventos com
`_ingested_at > max(_last_ingested_at) − 3h`, junta as transações que ganharam repasse novo
pela mesma regra e regrava só as afetadas. As 3 horas cobrem commits do ingestor fora de
ordem; como as agregações são idempotentes, a margem só custa leitura.

| Caso do lote 2 | Quantidade | Como é tratado |
|---|---|---|
| Transações novas | 328 | eventos novos pela marca d'água |
| Captura que vira estorno ou chargeback | 22 transações | estado salvo + evento novo |
| Linhas atrasadas (`created_at` de dias antes) | 63 linhas | entram porque o `_ingested_at` é novo. Uma janela de 3 dias em `created_at` perderia 43 transações; uma de 7 dias, 12 |
| Repasses de transações que já existiam | 88 transações | marca d'água de repasses |
| Repasse que chegou antes da transação (lote 1) | 17 | busca na ponte inteira quando a transação chega |
| Nome de merchant alterado | 3 merchants | o nome fica só em `dim_merchants` (table); desnormalizado no fato, 1.141 linhas divergiriam do full refresh |

### Prova da invariante

`python scripts/provar_invariante.py` monta bancos independentes: (A) lote 1 → build → lote 2
→ build incremental → build sem dados novos; (B) lote 1 + lote 2 → `build --full-refresh`;
(C) o cenário de produção, com a execução de 15 min limitada a partições recentes seguida
da diária. Compara intermediate e marts linha a linha (`EXCEPT ALL` nos dois sentidos):

```
  marts.fct_transactions             A=  8058  B=  8058  só_A=   0  só_B=   0  OK
  marts.fct_transaction_status_history A= 16332  B= 16332  só_A=   0  só_B=   0  OK
  ... (9 tabelas, A e C contra B)
Transações tocadas pelo lote 2 (novas, alteradas ou com repasse novo): 426
INVARIANTE OK
```

O script sai com código 1 se houver diferença e roda na CI.

### Como ficaria no BigQuery

```sql
raw.transactions   PARTITION BY DATE(_ingested_at)  CLUSTER BY transaction_id   -- ingestor
int_transactions   CLUSTER BY transaction_id
fct_transactions   PARTITION BY created_date_brt    CLUSTER BY merchant_id, payment_method, current_status
fct_settlements    PARTITION BY settlement_date     CLUSTER BY merchant_id
```

Os configs já estão nos modelos, condicionados a `target.type == 'bigquery'`, e o mesmo
código compila para os dois bancos: cada diferença de dialeto é uma macro com
`adapter.dispatch` ([ADR-0013](docs/adr/0013-escopo-de-compatibilidade-com-bigquery.md)).
`scripts/validar_bigquery.py` compila para o adaptador bigquery sem conexão e valida a
sintaxe na CI. Uma armadilha que muda número sem erro: `DATE_TRUNC(d, WEEK)` no BigQuery
começa no domingo; a macro usa `WEEK(MONDAY)`, senão a pergunta 3 mudaria de valor.

**Quanto cada execução escanearia** ⚠️ (estimativa com um cenário ilustrativo de 1 milhão
de transações por dia e 6 meses de histórico; o lote é pequeno demais para medir):

| Leitura numa execução de 15 min | Legado (rebuild) | Incremental |
|---|---|---|
| raw.transactions | histórico inteiro, ~90 GB | partição de hoje (e ontem pela margem): ≤ 1 GB |
| raw.settlements | tabela inteira, em cross join com transações | repasses novos + busca por `transaction_id` |
| fct_transactions | reescrita inteira | só as partições das transações afetadas |

O ponto de cuidado é o MERGE no destino: um chargeback hoje numa venda de 3 meses atrás cai
numa partição antiga. A execução de 15 min limita o MERGE às partições dos últimos 35 dias
(`incremental_predicates`; o crédito repassa em D+30 e chega com até 31 dias), e uma
execução diária sem limite aplica o resto, no máximo 24 horas depois
([ADR-0018](docs/adr/0018-orquestracao-dbt-cloud-e-slo.md)).

### Uma linha que chega depois da janela

Como a janela é sobre `_ingested_at`, uma linha **atrasada no negócio** (com `created_at` ou
`updated_at` antigos) entra na próxima execução, como as 63 do lote 2. O único jeito de
perder um dado é ele chegar com `_ingested_at` **anterior** à marca d'água menos 3 horas
(um backfill que grava o horário original, por exemplo). Para isso há uma **reconciliação
diária** ([ADR-0016](docs/adr/0016-reconciliacao-diaria-do-incremental.md)): os testes de
`tests/reconciliation/` recalculam o estado da fonte e, se acusarem diferença,
`scripts/reconciliar.py` faz o full refresh só da cadeia afetada.
`scripts/demonstrar_reconciliacao.py` prova o ciclo com um estorno gravado 5 horas antes da
marca d'água.

### Impacto na pergunta 4

O número de "estornos de hoje" só cresce ao longo do dia. A defasagem típica é de até 15
minutos de agendamento mais 16 a 29 minutos de atraso do ingestor (mediana e p95), com cauda
de dias: o 20/11 foi de 3 para 5 estornos depois do lote 2. O agente responde com "dados até
HH:MM", tirado de `reference__as_of_brt`, e avisa que os últimos ~45 minutos podem estar
incompletos ([detalhes](SEMANTIC_NOTES.md#pergunta-4-durante-o-dia-impacto-da-parte-4)).

---

## Parte 5 — Decisões

### Processo

1. **Ler os dados antes do código.** Perfilei os parquets antes de abrir o legado. Foi aí que
   apareceram as armadilhas que não estão no enunciado: 156 reentregas, 212 transações com
   eventos fora de ordem, 17 repasses que chegam antes da transação e 3 merchants
   renomeados.
2. **Rodar o legado e medir.** Adaptei o legado ao DuckDB só no dialeto, para cada problema
   do diagnóstico ter um número. A prova mais forte veio daí: o mesmo dado dá dois totais.
3. **Priorizar pelo que muda número publicado**, depois pelo que bloqueia as Partes 3 e 4.
4. **Desenhar o fato pensando no incremental desde o início**, com agregações associativas.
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
| Período da taxa de chargeback | Oficial por evento: chargebacks registrados no período sobre vendas do período (`chargeback_rate`); coorte como secundária (`chargeback_rate_by_cohort`) | É a régua das bandeiras, cuja multa recai sobre a credenciadora; a coorte do período corrente ainda vai subir (2 merchants acima de 2% contra 6). Substituiu o "agente pergunta" do ADR-0017 ([ADR-0020](docs/adr/0020-chargeback-regra-padrao-por-evento.md)) |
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
| Taxa de chargeback | Só por coorte | Primeiro, mostrar coorte e evento lado a lado e perguntar a regra; depois, uma regra padrão: evento oficial (régua das bandeiras), coorte secundária | No trimestre, 2 merchants passam de 2% por coorte e 6 por evento; perguntar a cada consulta deixava a decisão sem dono | [0017](docs/adr/0017-chargeback-duas-regras-e-agente-pergunta.md), [0020](docs/adr/0020-chargeback-regra-padrao-por-evento.md) |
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

1. **Alinhar definições com negócio e financeiro:** reconhecimento da receita de taxas e
   devolução em estorno, confirmação da régua de chargeback com Risco e o que é "volume". São as
   decisões que mais mudam número e hoje são suposições minhas.
2. **Colocar a orquestração em produção** na dbt Cloud: os jobs de 15 min, diário e de
   correção já estão desenhados como código em [`orchestration/`](orchestration/README.md)
   ([ADR-0018](docs/adr/0018-orquestracao-dbt-cloud-e-slo.md)), com freshness como gate.
3. **Expor a camada semântica ao agente** via API ou MCP, com saved queries e um conjunto de
   avaliação pergunta → consulta esperada.
4. **Snapshot de merchants (SCD 2)** e testes de anomalia de volume (queda de TPV por
   merchant, pico de chargeback).
5. **Taxa por transação** (ou tabela de MDR) para receita por meio de pagamento e receita
   estimada do dia.
6. **Observabilidade de custo:** labels por modelo no BigQuery e painel de bytes escaneados
   por execução.

---

## Parte 6 (extra) — Custo do BigQuery

Escolhi o extra de custo. Olhando só o código legado, em ordem de impacto provável:

1. **Rebuild completo do `revenue_report` a cada execução.** O custo é proporcional ao
   histórico inteiro e cresce todo mês, mesmo com volume diário estável. Se passaram a rodar
   com mais frequência para atender a "receita do dia", o custo multiplica pelo número de
   execuções. É a explicação mais provável para triplicar em um trimestre.
2. **Join `IN UNNEST` sem igualdade.** Sem chave de igualdade não há hash join: cada
   transação é comparada com cada repasse (16 mil × 2,9 mil = 47 milhões de comparações já no
   lote 1). Em on-demand os bytes são os mesmos, mas a query compete por slots; em
   capacity/editions vira custo direto.
3. **`stg_transactions` como view sem filtro e `SELECT *`.** Cada leitura relê o raw
   inteiro, incluindo `metadata` (JSON, a coluna mais larga).
4. **Sem clustering e com partição em data UTC.** Consultas por merchant leem todas as
   partições do período.
5. **Analistas consultando direto.** "Os números nunca batem" leva a consultas ad hoc sobre
   o raw para conferir, que é a tabela mais cara.

**Soluções implementadas:** fato incremental com marca d'água em `_ingested_at` e MERGE só
nas transações afetadas (Parte 4); ponte `stg_settlement_transactions` com join por
igualdade, e taxas lidas de `fct_settlements` sem join com transações; staging com colunas
explícitas (o JSON vira 3 colunas tipadas); fato particionado por `created_date_brt` e
clusterizado pelos filtros das perguntas da Parte 3; camada semântica como interface do
agente, no lugar de SQL livre sobre o raw. **Falta:** `require_partition_filter = true` no
raw, cotas por usuário e labels de custo por modelo.

A orquestração (o outro extra) ficou registrada como decisão no
[ADR-0018](docs/adr/0018-orquestracao-dbt-cloud-e-slo.md), porque o limite de 35 dias do
MERGE e a reconciliação diária da Parte 4 dependem dela.
