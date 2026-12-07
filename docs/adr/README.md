# Architecture Decision Records (ADRs)

Cada decisão estrutural do projeto tem um ADR: contexto, decisão, alternativas descartadas e
por quê, consequências, critério de sucesso, definition of done e plano de execução. O mapa que
liga cada etapa do desafio aos ADRs está em [`../roadmap_decisoes.md`](../roadmap_decisoes.md).

Para uma decisão nova, copie o [template](0000-template.md) com o próximo número. ADR aceito
não se edita: mudar de ideia gera um ADR novo que o substitui.

| ADR | Decisão | Etapa | Status |
|---|---|---|---|
| [0001](0001-registrar-decisoes-em-adrs.md) | Registrar decisões em ADRs e num mapa de decisões | transversal | Aceita |
| [0002](0002-codestyle-academy-dbt.md) | Adotar o estilo de código do academy-dbt | transversal | Aceita |
| [0003](0003-grao-e-status-atual-por-updated-at.md) | Fato com uma linha por transação e status atual por `updated_at` | Parte 2 | Aceita |
| [0004](0004-receita-de-taxas-no-grao-do-repasse.md) | Receita da FinLend = taxas, no grão do repasse | Partes 2 e 3 | Aceita |
| [0005](0005-datas-de-negocio-em-brasilia.md) | Datas de negócio em America/Sao_Paulo e relógio oficial | Partes 2 e 3 | Aceita |
| [0006](0006-incremental-por-ingested-at.md) | Incremental com janela em `_ingested_at` e agregações idempotentes | Parte 4 | Aceita |
| [0007](0007-camada-semantica-metricflow.md) | Camada semântica em MetricFlow, com definições explícitas | Parte 3 | Aceita |
| [0008](0008-orquestracao-e-slo-de-15-minutos.md) | Orquestração em três cadências e SLO de 15 min em 95% das execuções | Partes 4 e 6 | Substituída por 0018 |
| [0009](0009-ci-com-prova-da-invariante.md) | CI com `dbt build` e prova da invariante em cada PR | transversal | Aceita |
| [0010](0010-historico-de-merchants.md) | Merchants como SCD 1 agora, snapshot (SCD 2) depois | Partes 2 e 4 | Aceita / Proposta |
| [0011](0011-prefixos-de-coluna.md) | Não adotar agora os prefixos de tipo nas colunas | transversal | Rejeitada |
| [0012](0012-historico-de-status-com-valid-from-valid-to.md) | Histórico de status da transação com `valid_from` e `valid_to` | Partes 2 e 4 | Aceita |
| [0013](0013-escopo-de-compatibilidade-com-bigquery.md) | Mesmo código para DuckDB e BigQuery, com macros de dialeto | transversal | Aceita |
| [0014](0014-taxa-em-risco-e-repasse-de-venda-estornada.md) | Taxa em risco e repasse de venda já estornada | Partes 2 e 3 | Aceita |
| [0015](0015-intermediate-utc-e-marts-em-brasilia.md) | Estado em UTC na intermediate, fato só com datas de Brasília | Partes 2 e 4 | Aceita |
| [0016](0016-reconciliacao-diaria-do-incremental.md) | Reconciliação diária do incremental com full refresh condicional | Partes 4 e 6 | Aceita |
| [0017](0017-chargeback-duas-regras-e-agente-pergunta.md) | Taxa de chargeback com duas regras, e o agente pergunta qual usar | Parte 3 | Substituída por 0020 |
| [0018](0018-orquestracao-dbt-cloud-e-slo.md) | Orquestração na dbt Cloud, SLO separado do ingestor e MERGE limitado a 35 dias | Partes 4 e 6 | Aceita |
| [0019](0019-arquitetura-medalhao.md) | Arquitetura medalhão: todo mart lê da intermediate | Partes 2 e 4 | Aceita |
| [0020](0020-chargeback-regra-padrao-por-evento.md) | Taxa de chargeback oficial por evento (regra das bandeiras), coorte como secundária | Parte 3 | Aceita |
