# Roadmap e mapa de decisões

Este documento mostra, etapa por etapa do desafio, **qual pergunta precisava de resposta, o que
escolhemos, o que descartamos e por quê**. Cada decisão aponta para o ADR que a detalha
(contexto, critério de sucesso, definition of done e plano de execução) em
[`docs/adr/`](adr/README.md). No fim estão as decisões que **ainda precisamos tomar**.

Legenda de status: ✅ decidida e implementada · 🟡 proposta (desenhada, não implementada) ·
⚠️ suposição que precisa de validação com o negócio.

## Visão geral

```mermaid
flowchart LR
    P0["0. Ler os dados<br/>antes do código"] --> P1["1. Diagnóstico<br/>medido no lote 1"]
    P1 --> P2["2. Refatorar<br/>top 3 problemas"]
    P2 --> P3["3. Camada semântica<br/>para o agente"]
    P2 --> P4["4. Incremental<br/>15 min"]
    P4 --> P3
    P3 --> P5["5. Decisões<br/>README + ADRs"]
    P4 --> P6["6. Extra: custo<br/>e orquestração"]
    T["Transversal: estilo (ADR-0002),<br/>CI (ADR-0009)"] -.-> P2 & P3 & P4
```

**Ordem de prioridade usada:** primeiro o que muda número publicado sem ninguém perceber;
depois o que bloqueia as Partes 3 e 4; por último custo e higiene. O enunciado pede prioridade
nas Partes 2, 3 e 4 e o fato foi desenhado já pensando no incremental, porque é isso que torna
a invariante demonstrável.

---

## Etapa 0 — Por onde começar

| Pergunta | Escolha | Alternativas descartadas | Por quê |
|---|---|---|---|
| Começar pelo código legado ou pelos dados? | ✅ Perfilar os parquets primeiro | Ler o legado e corrigir o que parece errado | As armadilhas que importam não estão no enunciado: 156 reentregas, 212 transações fora de ordem, 17 repasses antes da transação, 3 merchants renomeados. Só aparecem nos dados |
| Diagnosticar por opinião ou por medida? | ✅ Rodar o legado no DuckDB e medir cada problema | Listar problemas lendo o SQL | "Os números nunca batem" só convence com número: o mesmo dado dá R$ 612 mil ou R$ 530 mil |

## Etapa 1 — Diagnóstico

```mermaid
flowchart TD
    A{"O problema muda um<br/>número publicado?"} -->|sim, em silêncio| B{"Outros problemas<br/>dependem dele?"}
    A -->|não| C["Higiene ou custo:<br/>entra onde for barato"]
    B -->|sim| D["Top 3: grão/status,<br/>fan-out de taxa, fuso"]
    B -->|não| E["Corrigido junto:<br/>definição de receita,<br/>taxa de chargeback"]
    C --> F["Custo: resolvido<br/>pelo incremental (Parte 4)"]
```

| Pergunta | Escolha | Alternativas descartadas | Por quê |
|---|---|---|---|
| Como ordenar os 12 problemas? | ✅ Gravidade no número de negócio, depois dependência | Ordem do código; gravidade técnica | Um erro que quebra o build é visto na hora; um número errado é publicado |
| `amount_cents / 100` é divisão inteira? | ✅ Não: rebaixado para baixa gravidade | Tratar como crítico (diagnóstico comum) | No BigQuery e no DuckDB `/` entre inteiros devolve FLOAT64. O problema real é dinheiro em float |
| Custo é top 3? | ✅ Não, é resolvido pela Parte 4 | Incluir no top 3 | Gasto alto não engana ninguém; número errado sim |

## Etapa 2 — Refatoração seletiva

```mermaid
flowchart TD
    S{"Qual é o status atual<br/>de uma transação?"} -->|"última linha que chegou<br/>(_ingested_at)"| X1["❌ erra 212 transações"]
    S -->|"evento mais recente<br/>(updated_at + precedência)"| OK1["✅ ADR-0003"]
    R{"Onde mora a taxa?"} -->|"em cada transação<br/>(join com o repasse)"| X2["❌ 2,93x a receita real"]
    R -->|"rateio por valor"| X3["❌ número inventado"]
    R -->|"no repasse + ponte"| OK2["✅ ADR-0004"]
    T{"Qual é o dia?"} -->|"date() em UTC"| X4["❌ 20,9% no dia errado"]
    T -->|"offset fixo -3h"| X5["❌ frágil, sem intenção"]
    T -->|"macro com fuso,<br/>colunas _utc e _brt"| OK3["✅ ADR-0005"]
```

| Pergunta | Escolha | Alternativas descartadas | Por quê | ADR |
|---|---|---|---|---|
| Grão do fato principal | ✅ Uma linha por transação, estado atual | Tabela de eventos como fato; snapshot SCD 2 | O agente erraria o dedup; histórico de status não foi pedido | [0003](adr/0003-grao-e-status-atual-por-updated-at.md) |
| Como escolher o status atual | ✅ `arg_max` por `updated_at`, desempate por precedência | `row_number` por `_ingested_at` | Medido: erra 212 transações | [0003](adr/0003-grao-e-status-atual-por-updated-at.md) |
| Taxa devolvida no estorno | ✅ Receita sem desconto + `fee_at_risk_brl` como estimativa (R$ 662,91) e pergunta ao financeiro ⚠️ | Descontar da receita; só registrar no README | Descontar afirma regra sem dado; só README não é consultável | [0014](adr/0014-taxa-em-risco-e-repasse-de-venda-estornada.md) |
| Venda desfeita antes do repasse e repassada (crédito D+30) | ✅ Flag + teste `warn` (115 casos, R$ 9.089,78) | Teste `error`; ignorar | O modelo não pode corrigir conciliação; travaria a execução de 15 min | [0014](adr/0014-taxa-em-risco-e-repasse-de-venda-estornada.md) |
| Histórico de status ("qual era o status em X") | ✅ `fct_transaction_status_history` com `[valid_from, valid_to)` e recálculo da transação inteira no incremental | Snapshot do dbt; fechar só a última linha; `9999-12-31` | Snapshot usa horário de ingestão; 153 eventos fora de ordem quebram o "fechar a última" | [0012](adr/0012-historico-de-status-com-valid-from-valid-to.md) |
| Deduplicar no staging ou no fato | ✅ No fato, com agregações idempotentes | Dedup no staging | O incremental precisaria reler tudo ou deduplicar duas vezes | [0003](adr/0003-grao-e-status-atual-por-updated-at.md) |
| O que é "receita" da FinLend | ✅ Taxas dos repasses ⚠️ | TPV (como o legado) | O enunciado diz que a taxa é "retida pela FinLend" | [0004](adr/0004-receita-de-taxas-no-grao-do-repasse.md) |
| Como ligar transação e repasse | ✅ Ponte com join por igualdade | `in unnest()`; `distinct` em cima do fan-out | Cross join filtrado no BigQuery; `distinct` em valor é frágil | [0004](adr/0004-receita-de-taxas-no-grao-do-repasse.md) |
| Quando reconhecer a taxa | ✅ `settlement_date` ⚠️ | `paid_at` | A taxa é retida no repasse; `paid_at` é o pagamento ao merchant | [0004](adr/0004-receita-de-taxas-no-grao-do-repasse.md) |
| Fuso e corte do dia | ✅ America/Sao_Paulo via macro com dispatch | Converter no BI; offset fixo; converter no staging | Um único ponto de conversão, testável, com dialeto BigQuery pronto | [0005](adr/0005-datas-de-negocio-em-brasilia.md) |
| Onde ficam as colunas `*_utc` | ✅ Estado em UTC em `int_transactions`; fato só com `*_brt` (40 → 34 colunas) | Manter UTC e BRT no fato; fato em UTC com view BRT; fato como table/view sobre a int | O consumidor fora da camada semântica não vê UTC; o incremental continua barato no BigQuery | [0015](adr/0015-intermediate-utc-e-marts-em-brasilia.md) |
| Camadas do DAG | ✅ Medalhão: staging = bronze, intermediate = prata (UTC, estado dos incrementais), marts = ouro (`*_brt`); todo mart lê da prata, verificado na CI | Renomear pastas para bronze/silver/gold; só `fct_transactions` na int; int `ephemeral` | Uma regra só, sem quebrar schemas e seletores; prata consultável ao investigar | [0019](adr/0019-arquitetura-medalhao.md) |
| Histórico do merchant | ✅ SCD 1; 🟡 snapshot SCD 2 depois | Nome no fato; agrupar por nome | Nome no fato quebra a invariante; a fonte não tem histórico | [0010](adr/0010-historico-de-merchants.md) |
| Estilo de código | ✅ academy-dbt (formatação e estrutura) | Estilo misto; guia da dbt Labs; SQLFluff agora | Padrão que o Leonardo pratica; SQLFluff fica para o CI | [0002](adr/0002-codestyle-academy-dbt.md) |
| Prefixos de coluna (`vl_`, `nk_`...) | Não adotar na entrega | Renomear tudo | Mexe em todos os arquivos e nos resultados já conferidos | [0011](adr/0011-prefixos-de-coluna.md) |

**Critério de sucesso da etapa:** `dbt build` sem erro no lote 1 (89 testes ok + 2 avisos
intencionais: repasse que chega antes da transação e repasse de venda já desfeita), teste singular de status recalculado
sem divergência, conciliação de taxas fonte = fato = resumo.

## Etapa 3 — Camada semântica para IA

```mermaid
flowchart TD
    F{"Ferramenta"} -->|"Cube"| X1["❌ precisa de servidor;<br/>reprodução mais difícil"]
    F -->|"MetricFlow no projeto dbt"| OK1["✅ ADR-0007"]
    C{"Taxa de chargeback:<br/>qual período?"} -->|"só coorte (ADR-0007)"| X5["❌ subestima o período corrente<br/>(2 × 6 merchants acima de 2%)"]
    C -->|"as duas + agente pergunta (ADR-0017)"| X2["❌ não decide;<br/>resposta longa a cada consulta"]
    C -->|"evento oficial + coorte secundária"| OK2["✅ ADR-0020 ⚠️"]
    H{"O que é 'hoje'?"} -->|"current_date"| X3["❌ não reproduzível,<br/>contradiz o enunciado"]
    H -->|"max(_ingested_at) em Brasília,<br/>rpt_reference_dates"| OK3["✅ ADR-0005"]
    G{"Corte de chargeback > 2%"} -->|"filtro de métrica do MetricFlow"| X4["❌ ignora o intervalo,<br/>devolve merchant errado"]
    G -->|"aplicar sobre o resultado"| OK4["✅ armadilha 6 do SEMANTIC_NOTES"]
```

| Pergunta | Escolha | Alternativas descartadas | Por quê | ADR |
|---|---|---|---|---|
| Cube ou MetricFlow | ✅ MetricFlow | Cube; views SQL "amigáveis" | Roda no DuckDB sem servidor e mostra o SQL gerado; views são SQL livre com outro nome | [0007](adr/0007-camada-semantica-metricflow.md) |
| O que é "volume" | ✅ Capturadas alguma vez ⚠️ | Só as hoje `captured`; todas as tentativas | Venda que aconteceu e foi estornada aconteceu; falha não é venda | [0007](adr/0007-camada-semantica-metricflow.md) |
| Período da taxa de chargeback | ✅ Oficial por evento (regra das bandeiras); coorte como secundária ⚠️ | Agente pergunta a regra (ADR-0017); só coorte; só evento; média das taxas | No trimestre, 6 merchants passam de 2% por evento e 2 por coorte; a coorte do período corrente ainda vai subir; a multa da bandeira recai sobre a credenciadora | [0020](adr/0020-chargeback-regra-padrao-por-evento.md) |
| Tempo dos estornos de "hoje" | ✅ `refunded_at_brt` | `created_at_brt` | "Estornadas hoje" é o estorno de hoje, não a venda de hoje | [0007](adr/0007-camada-semantica-metricflow.md) |
| "Último mês", "última semana" | ✅ Mês-calendário e semana seg–dom anteriores (confirmado pelo Leonardo) | Últimos 30 e 7 dias | Padrão de relatório financeiro; o agente cita a alternativa | [0005](adr/0005-datas-de-negocio-em-brasilia.md) |
| Saída reproduzível | ✅ Desempate por merchant na pergunta 2 | Ordenar só pela taxa | Empates mudavam a ordem a cada execução | [0007](adr/0007-camada-semantica-metricflow.md) |

**Critério de sucesso da etapa:** as 5 perguntas respondidas pela camada semântica, conferidas
com SQL independente sobre o raw, e `scripts/perguntas_semanticas.sh` reexecutado sem mudar
nenhum número em `resultados/`.

## Etapa 4 — Near real time

```mermaid
flowchart TD
    W{"Janela de reprocessamento"} -->|"N dias de created_at"| X1["❌ 3 dias perdem 43 transações;<br/>7 dias perdem 12 (ADR-0016)"]
    W -->|"_ingested_at - 3h"| OK1["✅ ADR-0006"]
    E{"Estratégia"} -->|"append + dedup na leitura"| X2["❌ dedup em toda consulta"]
    E -->|"insert_overwrite por partição"| X3["❌ status antigo reescreve<br/>partição inteira"]
    E -->|"microbatch por event_time"| X4["❌ volta ao problema<br/>das linhas atrasadas"]
    E -->|"merge / delete+insert por transaction_id<br/>com agregações idempotentes"| OK2["✅ ADR-0006"]
    OK2 --> P{"Como provar?"}
    P -->|"script com dois bancos<br/>e EXCEPT ALL"| OK3["✅ provar_invariante.py"]
    OK3 --> CI["✅ CI em cada PR<br/>ADR-0009"]
    OK1 --> R{"E a linha que chega<br/>antes da margem?"}
    R -->|"full refresh semanal às cegas"| X5["❌ caro e até 7 dias errado"]
    R -->|"teste diário + full refresh<br/>só da cadeia afetada"| OK4["✅ ADR-0016"]
    OK2 --> L{"Limite do MERGE<br/>na execução de 15 min"}
    L -->|"30 dias"| X6["❌ 403 repasses de crédito<br/>(D+30, chegam com 31 dias) esperam o diário"]
    L -->|"35 dias"| OK5["✅ ADR-0018: 0 repasses adiados"]
```

| Pergunta | Escolha | Alternativas descartadas | Por quê | ADR |
|---|---|---|---|---|
| Estratégia incremental | ✅ `merge` (BigQuery) / `delete+insert` (DuckDB) por `transaction_id` | `append`; `insert_overwrite`; microbatch; snapshot | Substitui a linha inteira da transação afetada; os outros perdem atrasos ou reescrevem demais | [0006](adr/0006-incremental-por-ingested-at.md) |
| Janela | ✅ `_ingested_at` com margem de 3h ⚠️ | N dias de `created_at` | Medido no lote 2 | [0006](adr/0006-incremental-por-ingested-at.md) |
| Repasse que chega antes da transação | ✅ Buscar na ponte inteira | Só repasses novos | 17 casos no lote 1 | [0006](adr/0006-incremental-por-ingested-at.md) |
| Prova da invariante | ✅ Script com dois bancos independentes | Teste dbt único | O teste vê só um banco; a invariante compara dois caminhos | [0006](adr/0006-incremental-por-ingested-at.md) |
| Linha que chega antes da margem de 3h | ✅ Reconciliação diária (teste `warn`) + full refresh só da cadeia afetada | Full refresh semanal ou diário às cegas; lookback maior; teste `error` | Corrige em até 24h e só paga o rebuild quando há erro (~US$ 12/mês de teste ⚠️) | [0016](adr/0016-reconciliacao-diaria-do-incremental.md) |
| Partições antigas no BigQuery | ✅ `incremental_predicates` de **35 dias** (var `limit_merge_days`, só na execução de 15 min) + diária sem limite com lookback de 27h | 30 dias; sempre sem limite; full refresh diário; limitar a int | Crédito repassa em D+30 e o vínculo chega com 30 ou 31 dias: com 30 dias, 403 repasses (~6%) esperariam o diário; com 35, nenhum. Dias 32–35 são margem para dia útil ⚠️ | [0018](adr/0018-orquestracao-dbt-cloud-e-slo.md) |
| Código para DuckDB e BigQuery | ✅ Mesmo código, macros com dispatch, validação de sintaxe BigQuery sem conexão na CI | Só DuckDB + README (recomendação inicial); `if target.type` nos modelos; dois projetos | Escolha do Leonardo; a semana de domingo do BigQuery mudaria a pergunta 3 sem erro | [0013](adr/0013-escopo-de-compatibilidade-com-bigquery.md) |
| O que é "pronto" para o near real time | ✅ SLO em duas partes: dbt (execução ≤ 15 min e defasagem raw → fato ≤ 15 min, 95%) e ponta a ponta ≤ 45 min em 95% (hoje 40,5) | SLO único de 30 min; 100% das execuções; cadência de 10 ou 5 min | O ingestor sozinho tem p95 de 29 min; 15 → 10 min custa +50% de execuções para −3,9 min de p95 | [0018](adr/0018-orquestracao-dbt-cloud-e-slo.md) |

**Critério de sucesso da etapa:** `provar_invariante.py` com 0 linhas de diferença nas quatro
tabelas de marts (cinco, com o histórico de status) e segunda execução sem dados novos idêntica (verificado em 2026-12-07, também
depois da refatoração de estilo).

## Etapa 5 — Documento de decisões

| Pergunta | Escolha | Alternativas descartadas | Por quê | ADR |
|---|---|---|---|---|
| Onde registrar decisões | ✅ README (resumo) + ADRs (detalhe) + este mapa | Só README; wiki externa; só comentários | Justificativa versionada com o código, com alternativas e status | [0001](adr/0001-registrar-decisoes-em-adrs.md) |
| Como garantir que nada regrida | ✅ CI com build + invariante | Rodar à mão; dbt Cloud CI | Roda em DuckDB, sem segredo, em minutos | [0009](adr/0009-ci-com-prova-da-invariante.md) |

## Etapa 6 — Extra (custo e orquestração)

| Pergunta | Escolha | Alternativas descartadas | Por quê | ADR |
|---|---|---|---|---|
| Qual extra fazer | ✅ Custo, com esboço de orquestração | Só orquestração | O custo sai direto da leitura do legado e já é resolvido pelas Partes 2 e 4 | — |
| Cadências em produção | ✅ dbt Cloud: job de 15 min, diário 3h (reconciliação com severidade `error`) e job de correção encadeado quando o diário falha | Airflow; só 15 min; streaming | Escolha do Leonardo (domina dbt); a Cloud dá lock e duração por execução; Airflow só se o ingestor já estiver lá | [0018](adr/0018-orquestracao-dbt-cloud-e-slo.md) |

---

## Decisões que ainda precisamos tomar

Em ordem de impacto no número publicado. Cada uma tem dono e o ADR onde a resposta entra.

| # | Decisão em aberto | Quem decide | Hoje assumimos | ADR |
|---|---|---|---|---|
| 1 | Devolução de taxa em estorno (R$ 662,91 em risco) e repasse de venda já desfeita (R$ 9.089,78): pagamento a mais ou compensado? | Financeiro | Sem devolução; medido como taxa em risco e flag ⚠️ | [0014](adr/0014-taxa-em-risco-e-repasse-de-venda-estornada.md) |
| 1b | Reconhecimento da receita de taxas (`settlement_date` × `paid_at`) | Financeiro | `settlement_date` ⚠️ | [0004](adr/0004-receita-de-taxas-no-grao-do-repasse.md) |
| 2 | Confirmar que a régua de Risco é a das bandeiras (2% sobre chargebacks registrados no período) | Risco / produto | Por evento, coorte como secundária ⚠️ | [0020](adr/0020-chargeback-regra-padrao-por-evento.md) |
| 3 | Definição de "volume": capturadas alguma vez × capturadas e não estornadas | Produto | Capturadas alguma vez ⚠️ | [0007](adr/0007-camada-semantica-metricflow.md) |
| 4 | Meta ponta a ponta de 30 min | Engenharia de dados (ingestor) | 45 min ponta a ponta; dbt ≤ 15 min ⚠️ | [0018](adr/0018-orquestracao-dbt-cloud-e-slo.md) |
| 5 | Criar os jobs na dbt Cloud e os alertas | Analytics engineering | Código pronto (limite, reconciliação, medição); jobs não criados 🟡 | [0018](adr/0018-orquestracao-dbt-cloud-e-slo.md) |
| 6 | Snapshot SCD 2 de merchants | Analytics engineering | Não implementado 🟡 | [0010](adr/0010-historico-de-merchants.md) |
| 7 | Exigir o check de CI para merge na `main` | Leonardo (configuração do repositório) | Workflow criado, proteção não configurada | [0009](adr/0009-ci-com-prova-da-invariante.md) |
| 8 | Revisar a seção "Uso de IA" do README com o uso real | Leonardo | Texto rascunhado | — |

## Como usar este mapa para trabalhar com IA

Cada ADR termina com um **plano de execução** em checklist. Para retomar uma decisão em aberto,
abra o ADR, peça ao assistente para seguir o plano na ordem e marcar cada etapa, e registre
qualquer mudança de rumo como um ADR novo. As convenções que o código deve seguir estão no
[ADR-0002](adr/0002-codestyle-academy-dbt.md).
