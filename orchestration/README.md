# Orquestração

Decisão: [ADR-0018](../docs/adr/0018-orquestracao-dbt-cloud-e-slo.md). Os jobs da dbt Cloud
estão definidos como código em [`dbt_cloud/jobs.yml`](dbt_cloud/jobs.yml), no formato do
[dbt-jobs-as-code](https://github.com/dbt-labs/dbt-jobs-as-code) (ferramenta da dbt Labs). Com
isso, mudar um job é um PR revisado, e não um clique na interface.

## Visão geral

```mermaid
flowchart LR
    ING["Ingestor<br/>grava raw.transactions<br/>e raw.settlements"] --> RAW[("raw")]
    RAW --> J15["Job 15 min<br/>*/15 * * * *"]
    RAW --> JD["Job Diário 3h<br/>0 6 * * * UTC"]
    JD -->|"terminou com erro<br/>status 20"| JC["Job Correção"]
    J15 --> MARTS[("marts<br/>fct_transactions, fct_settlements,<br/>rpt_reference_dates ...")]
    JD --> MARTS
    JC --> MARTS
    MARTS --> SEM["Camada semântica<br/>MetricFlow"] --> AG["Agente de IA<br/>dados até HH:MM"]
    PR["Pull request"] --> JCI["Job CI Slim<br/>+ GitHub Actions"]
    LOCK{{"Lock: um job por vez<br/>no ambiente prod"}} -.- J15 & JD & JC
```

## Job 15 min: o near real time

```mermaid
flowchart TD
    S(["Agendador<br/>a cada 15 min"]) --> F["1. dbt source freshness<br/>raw.transactions"]
    F --> FQ{"Último _ingested_at<br/>há quanto tempo?"}
    FQ -->|"menos de 1h"| B
    FQ -->|"1h a 6h: aviso"| B
    FQ -->|"mais de 6h: erro"| A1["Para aqui e alerta:<br/>ingestor parado,<br/>não gasta o build"]
    B["2. dbt build<br/>DAG inteiro menos time spine<br/>e testes full_scan"] --> INT["int_transactions<br/>incremental, UTC,<br/>marca d'água _ingested_at - 3h"]
    INT --> FCT["fct_transactions<br/>MERGE só nas partições<br/>dos últimos 35 dias"]
    B --> OUT["fct_settlements, histórico de status,<br/>dim_merchants, rpt_reference_dates"]
    FCT --> T{"Testes error<br/>passaram?"}
    OUT --> T
    T -->|"sim"| OK(["Pronto: agente vê<br/>dados até HH:MM"])
    T -->|"não"| A2["Alerta no canal de dados<br/>retry 2x"]
    FCT -.->|"vendas com mais de 35 dias"| ADI["Ficam para o Diário<br/>no máximo 24h"]
```

**Por que 35 dias:** o crédito repassa em D+30 e o vínculo com o repasse chega quando a venda
tem 30 ou 31 dias. Com 30 dias, 403 repasses por lote esperariam o diário; com 35, nenhum.

## Job Diário 3h e Job Correção: a rede de segurança

```mermaid
flowchart TD
    S(["Agendador<br/>03:00 em Brasília"]) --> B["1. dbt build completo<br/>sem limite de partições<br/>lookback de 27h"]
    B --> AP["Aplica o que o 15 min adiou<br/>vendas com mais de 35 dias"]
    B --> TT["Todos os testes,<br/>inclusive full_scan"]
    TT --> R{"Reconciliação<br/>estado salvo = recálculo da fonte?<br/>severidade error"}
    R -->|"sim"| OK(["Diário OK"])
    R -->|"não: job falha"| C["Job Correção<br/>disparado pelo erro do Diário"]
    C --> FR["dbt build --full-refresh<br/>int_transactions+ e<br/>fct_transaction_status_history+"]
    FR --> R2{"Reconciliação<br/>de novo"}
    R2 -->|"zerou"| OK2(["Corrigido em até 24h"])
    R2 -->|"ainda diverge"| AL["Alerta: investigar<br/>a fonte ou o ingestor"]
```

O que a reconciliação pega: uma linha que chegou com `_ingested_at` antigo, por exemplo um
backfill que grava o horário original, fica fora do incremental. Na demonstração
(`scripts/demonstrar_reconciliacao.py`), um estorno nessa situação é acusado e corrigido.

## Um dia na produção

```mermaid
gantt
    title Execuções num dia (horário de Brasília)
    dateFormat HH:mm
    axisFormat %H:%M
    section 15 min
    96 execuções de 15 em 15 min :active, 00:00, 24h
    section Diário
    Build completo e reconciliação :crit, 03:00, 30m
    section Correção
    Só se o Diário falhar :03:30, 30m
```

Enquanto o Diário roda, a execução de 15 min espera na fila (lock da dbt Cloud) e roda logo
depois.

| Job | Quando | O que garante |
|---|---|---|
| 15 min | `*/15 * * * *` | Receita do dia atualizada; SLO: ≤ 15 min em 95% e defasagem raw → fato ≤ 15 min |
| Diário 3h | `0 6 * * *` UTC | Mudanças em vendas com mais de 35 dias, todos os testes, reconciliação |
| Correção | fim do Diário com erro | Full refresh só da cadeia incremental, e só quando há divergência |
| CI (Slim) | cada PR | Só os modelos alterados e o que depende deles |

## Como aplicar

```bash
pip install dbt-jobs-as-code
export DBT_API_KEY=...   # token de serviço da dbt Cloud; nunca commitar
dbt-jobs-as-code plan orchestration/dbt_cloud/jobs.yml --vars-yml orchestration/dbt_cloud/vars_prod.yml
dbt-jobs-as-code sync orchestration/dbt_cloud/jobs.yml --vars-yml orchestration/dbt_cloud/vars_prod.yml
```

Depois do primeiro `sync`, preencher `job_id_diario` em `vars_prod.yml` com o id do job
"FinLend - Diário 3h" e rodar `sync` de novo, para ligar o encadeamento da Correção.

## Equivalente local

| Na dbt Cloud | Local / CI |
|---|---|
| Job 15 min | `dbt build --exclude tag:legacy tag:full_scan metricflow_time_spine --vars '{limit_merge_days: 35}'` |
| Diário + Correção | `dbt build` e `python scripts/reconciliar.py` |
| Duração por execução (Admin API) | `python scripts/medir_slo.py --runs target/run_results.json --db finlend.duckdb` |

> ⚠️ **Suposição:** o arquivo não foi aplicado numa conta dbt Cloud real (o desafio não tem uma);
> os ids em `vars_prod.yml` são fictícios. Conferir com `plan` antes do `sync`.
