# Orquestração

Decisão: [ADR-0018](../docs/adr/0018-orquestracao-dbt-cloud-e-slo.md). Os jobs da dbt Cloud
estão definidos como código em [`dbt_cloud/jobs.yml`](dbt_cloud/jobs.yml), no formato do
[dbt-jobs-as-code](https://github.com/dbt-labs/dbt-jobs-as-code) (ferramenta da dbt Labs). Com
isso, mudar um job é um PR revisado, e não um clique na interface.

```
                        dbt Cloud (ambiente prod; um job por vez = lock)
 ┌──────────────────────────────────────────────────────────────────────────────────┐
 │ FinLend - 15 min        */15 * * * *                                             │
 │   1. dbt source freshness        (6h sem dados -> erro, para aqui, alerta)       │
 │   2. dbt build --exclude tag:full_scan metricflow_time_spine                     │
 │        --vars '{limit_merge_days: 35}'   (inclui o relógio rpt_reference_dates)  │
 ├──────────────────────────────────────────────────────────────────────────────────┤
 │ FinLend - Diário 3h     0 6 * * *  (03:00 em Brasília)                           │
 │   1. dbt build --vars '{incremental_lookback_hours: 27,                          │
 │                         reconciliation_severity: error}'                         │
 │          │ terminou com erro (status 20)?                                        │
 │          v                                                                       │
 │ FinLend - Correção      disparado pelo fim do Diário com erro                    │
 │   1. dbt build --full-refresh -s int_transactions+ fct_transaction_status_history+│
 │   2. dbt test -s tag:reconciliation   (ainda diverge -> falha e alerta)          │
 ├──────────────────────────────────────────────────────────────────────────────────┤
 │ FinLend - CI (Slim)     a cada PR: dbt build -s state:modified+ (defer em prod)  │
 └──────────────────────────────────────────────────────────────────────────────────┘
 GitHub Actions (.github/workflows/ci.yml): build do lote 1, prova da invariante,
 demonstração da reconciliação e validação BigQuery em cada PR.
```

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
