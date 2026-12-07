# ADR-0018: Orquestração na dbt Cloud, SLO separado do ingestor e MERGE limitado a 35 dias

- **Status:** Aceita (desenho dos jobs; o código do limite, da reconciliação e da medição está implementado)
- **Data:** 2026-12-07
- **Etapa do desafio:** Partes 4 e 6 (substitui o [ADR-0008](0008-orquestracao-e-slo-de-15-minutos.md))
- **Decisores:** Leonardo

## Contexto

O [ADR-0008](0008-orquestracao-e-slo-de-15-minutos.md) era uma proposta escrita antes de três
mudanças: o estado foi para `int_transactions` ([ADR-0015](0015-intermediate-utc-e-marts-em-brasilia.md)),
o full refresh semanal virou reconciliação diária ([ADR-0016](0016-reconciliacao-diaria-do-incremental.md))
e faltava escolher a ferramenta. Na discussão da decisão 6 medimos o ritmo dos dados:

| Medida (lote 2, 20/11 a 25/11) | Valor |
|---|---|
| Linhas novas por janela de 15 min | mediana 2, p95 4, máximo 6 |
| Atraso do ingestor (evento → `_ingested_at`) | mediana 16 min, p95 29 min |
| Linhas mais de 1h atrasadas | 560 de 16.761 (3,3%), cauda de dias |
| Build incremental local | 3,5 s |

Simulação com o atraso real de cada linha (e 2 min por execução ⚠️): tempo do evento até o
agente ver o dado, por cadência do dbt.

| Cadência | Execuções/dia | ≤ 30 min | p95 | Custo BigQuery ⚠️ |
|---|---|---|---|---|
| **15 min** | 96 | 66,7% | 40,5 min | ~US$ 6/mês |
| 10 min | 144 | 75,7% | 36,6 min | ~US$ 9/mês |
| 5 min | 288 | 84,6% | 33,1 min | ~US$ 17/mês |
| 1 min | 1.440 | 91,5% | 31,0 min | ~US$ 85/mês (inviável em lote) |

Ganho marginal: 15 → 10 min custa +50% de execuções para −3,9 min de p95. O atraso dominante é
o do ingestor (29 min de p95), que nenhuma cadência do dbt reduz.

## Decisão

### 1. SLO em duas partes

| Indicador | Meta | Dono | Como medir |
|---|---|---|---|
| Duração da execução de 15 min | ≤ 15 min em 95% das execuções (janela de 7 dias) | analytics engineering | Admin API da dbt Cloud; localmente `scripts/medir_slo.py --runs` |
| Defasagem do dbt (raw → fato) | ≤ 15 min em 95% das medições | analytics engineering | `max(_ingested_at)` do raw − `max(_last_ingested_at)` do fato; `scripts/medir_slo.py --db` |
| Ponta a ponta (evento → agente) | ≤ 45 min em 95% (hoje 40,5 min) | compartilhado | atraso do ingestor + defasagem do dbt |
| Ponta a ponta 30 min | meta futura | engenharia de dados (ingestor) | exige p95 do ingestor ~15 min |
| Testes `error` falhando | 0 | analytics engineering | alerta |

Cadência mantida em **15 min**: é o requisito do produto e o melhor custo-benefício. O agente
sempre responde com "dados até HH:MM" (`rpt_reference_dates`).

### 2. dbt Cloud com três jobs (escolha do Leonardo)

```
 Job "15 min"   cron */15 * * * *
   1. dbt source freshness            (raw parado -> erro, alerta, não segue)
   2. dbt build --exclude tag:full_scan metricflow_time_spine
          --vars '{limit_merge_days: 35}'
 Job "Diário 3h"  cron 0 6 * * *  (3h em Brasília = 6h UTC)
   1. dbt build --vars '{incremental_lookback_hours: 27, reconciliation_severity: error}'
          (sem limite de partições, todos os testes, inclusive reconciliação)
 Job "Correção"  disparado ao fim do "Diário 3h" quando termina com erro
   1. dbt build --full-refresh -s int_transactions+ fct_transaction_status_history+
   2. dbt test -s tag:reconciliation   (se ainda falhar -> alerta)
 CI  Slim CI da Cloud (state:modified+) ou o workflow atual do GitHub Actions
```

- **Código dos jobs:** [`orchestration/dbt_cloud/jobs.yml`](../../orchestration/dbt_cloud/jobs.yml)
  (formato dbt-jobs-as-code; aplicado com `plan`/`sync`). Diagramas Mermaid de cada job e equivalente local em
  [`orchestration/README.md`](../../orchestration/README.md).
- **O job de 15 min roda o DAG inteiro** (menos o time spine estático e os testes `full_scan`),
  e não só `int_transactions+`: o relógio `rpt_reference_dates`, o histórico de status e
  `dim_merchants` também precisam estar em dia (o ADR-0008 deixava o relógio de fora, e o
  "agora" do agente ficaria parado até o diário).
- **Lock:** a dbt Cloud não roda dois jobs do mesmo ambiente ao mesmo tempo; o job seguinte entra
  na fila.
- **Por que `reconciliation_severity: error` no diário:** a dbt Cloud não executa Python
  (`scripts/reconciliar.py`) nem ramifica por aviso. Com severidade `error`, a divergência faz o
  job falhar, e o encadeamento "ao terminar com erro" dispara o job de correção. O
  `reconciliar.py` continua sendo o equivalente local e da CI, e define o que cada teste corrige.
- **Lookback de 27h no diário:** 24h entre execuções diárias + 3h de margem. Relê o que a execução
  de 15 min adiou por causa do limite de partições.

### 3. MERGE do fato limitado aos últimos 35 dias na execução de 15 min

Com `--vars '{limit_merge_days: 35}'`, `fct_transactions` usa `incremental_predicates` em
`created_date_brt >= hoje − 35` (poda de partição no BigQuery) e deixa as transações mais antigas
para o diário. **Por que 35 e não 30:**

| Idade da venda quando a mudança chega | Vínculos de repasse | Eventos de status |
|---|---|---|
| até 30 dias | 6.405 | 16.446 |
| **31 dias** | **403** | 2 |
| 32 a 35 dias | 0 | 9 |
| mais de 35 dias | 0 | 36 |

| Limite | Repasses adiados para o diário | Eventos adiados |
|---|---|---|
| 30 dias | **403** (~6% dos repasses, todos crédito) | 47 |
| **35 dias** | **0** | 36 |

O crédito repassa em D+30 e o vínculo chega com 30 ou 31 dias. Com 30, toda venda de crédito
ficaria até 24h sem aparecer como repassada. Os dias 32 a 35 são margem para repasse que caia em
dia útil ⚠️ (nos lotes o D+30 é exato). Custo: 5 partições a mais por MERGE (~17% de leitura no
destino).

## Alternativas consideradas

| Alternativa | Por que foi descartada |
|---|---|
| Airflow (Cosmos) | Ramifica e roda Python nativamente, mas é mais infraestrutura; seria a escolha se o ingestor já fosse orquestrado lá (dbt dispararia ao fim da ingestão) |
| Cadência de 10 ou 5 min | −3,9 / −7,4 min de p95 por +50% / +200% de execuções; o atraso dominante é o do ingestor |
| Streaming (Storage Write API, continuous queries) | Latência de segundos, que ninguém pediu; arquitetura nova e cara de operar |
| SLO único ponta a ponta de 30 min | Nasceria violado (o ingestor sozinho tem p95 de 29 min) e não teria dono claro |
| Limite de 30 dias | Adia 403 repasses de crédito por dia (tabela acima) |
| Sem limite de partições | MERGE em partições antigas 96 vezes por dia; custo cresce com o histórico |
| Limite também na int | `int_transactions` não é particionada (lida por `transaction_id`); limitar não poda nada |

## Consequências

- **Positivas:** SLO com dono por parte; o limite é configuração (`var`), desligado por padrão, e a
  prova da invariante cobre o cenário com limite; três jobs simples na ferramenta que o time
  domina.
- **Negativas / custos:** mudança em transação com mais de 35 dias aparece com até 24h de atraso;
  testes `full_scan` só rodam no diário e na CI; depende do encadeamento de jobs da dbt Cloud.

## Critério de sucesso

- `scripts/provar_invariante.py` cenário C: execução de 15 min com limite + diária = full refresh,
  0 linhas de diferença nas 6 tabelas (na simulação, limite de 10 dias adia 89 transações e a
  diária as aplica; com 35 dias nenhuma transação do lote 2 é adiada).
- Em produção, após 7 dias: p95 da duração ≤ 15 min, p95 da defasagem do dbt ≤ 15 min, p95 ponta a
  ponta ≤ 45 min.

## Definition of done

- [x] `limit_merge_days` + `incremental_predicates` em `fct_transactions` (DuckDB e BigQuery).
- [x] Tag `full_scan` nos testes que varrem tudo; teste `reconcile_fct_transactions_with_int`.
- [x] `reconciliation_severity` configurável para o job diário.
- [x] `scripts/medir_slo.py` (duração p95 e defasagem).
- [x] Cenário C na prova da invariante; modo `incremental_limite` na validação BigQuery.
- [x] Jobs definidos como código em `orchestration/dbt_cloud/jobs.yml`.
- [ ] Aplicar na conta dbt Cloud (`sync`) e configurar o alerta (fora do escopo do desafio).

## Plano de execução

1. [x] Código do limite e testes `full_scan`.
2. [x] Prova do cenário de produção.
3. [x] Medição do SLO.
4. [ ] dbt Cloud: jobs, encadeamento e alertas; uma semana em sombra antes de alertar.
5. [ ] Pedir ao time do ingestor a redução do p95 para ~15 min.

## Suposições

> ⚠️ **Suposição:** 2 min por execução no BigQuery e os custos da tabela de cadências são
> estimativas sobre o cenário do README (1 milhão de transações por dia); medir no primeiro mês.
>
> ⚠️ **Suposição:** repasse de crédito pode cair em dia útil seguinte na vida real (margem dos dias
> 32 a 35); nos lotes o D+30 é exato.
>
> ⚠️ **Suposição:** a Franq usa ou pode usar dbt Cloud com encadeamento de jobs por status.

## Referências

- `models/marts/fct_transactions.sql`, `macros/timezone.sql` (`business_today`, `subtract_days`)
- `scripts/medir_slo.py`, `scripts/provar_invariante.py`, `scripts/reconciliar.py`
- [ADR-0008](0008-orquestracao-e-slo-de-15-minutos.md), [ADR-0015](0015-intermediate-utc-e-marts-em-brasilia.md), [ADR-0016](0016-reconciliacao-diaria-do-incremental.md)
