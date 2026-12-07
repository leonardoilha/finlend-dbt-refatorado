-- Consultas do diagnóstico (docs/diagnostico.md). Rodar sobre o lote 1 após:
--   python scripts/carregar_lote.py 1
--   dbt build
--   dbt run -s tag:legacy --vars '{enable_legacy: true}'
-- Ex.: duckdb finlend.duckdb < target/compiled/finlend/analyses/diagnostico_lote1.sql

-- P1. Versão escolhida pelo legado x status atual real
select l.status as status_legado, f.current_status as status_real, count(*) as n,
       sum(l.revenue_impact) as receita_legado, sum(f.net_amount_brl) as receita_correta
from legacy.legacy_revenue_report l
join {{ ref('fct_transactions') }} f using (transaction_id)
group by all order by all;

-- P1. Armadilha da correção ingênua: "última linha que chegou" x "último evento"
with x as (
    select transaction_id,
           arg_max(status, _ingested_at) as por_chegada,
           arg_max(status, updated_at)   as por_evento
    from {{ source('raw', 'transactions') }}
    where status <> 'test'
    group by 1
)
select por_chegada, por_evento, count(*) from x where por_chegada <> por_evento group by all;

-- P2. Fan-out da taxa do repasse
select (select sum(total_fees) from legacy.legacy_merchant_summary)     as taxas_legado,
       (select sum(fee_amount_cents) / 100.0 from {{ source('raw', 'settlements') }}) as taxas_reais;

select count(*) as repasses_com_mais_de_uma_transacao
from (select settlement_id from legacy.legacy_revenue_report
      where settlement_id is not null group by 1 having count(*) > 1);

-- P4. Fuso horário: transações capturadas cujo dia UTC difere do dia em Brasília
select count(*) as capturadas,
       count(*) filter (where cast(created_at_utc as date) <> created_date_brt) as dia_errado
from {{ ref('fct_transactions') }}
where is_captured;

-- P8. Taxa de chargeback: legado x correta
select l.merchant_id, l.chargeback_rate as taxa_legado, m.chargeback_rate as taxa_correta
from legacy.legacy_merchant_summary l
join {{ ref('merchant_summary') }} m using (merchant_id)
order by m.chargeback_rate desc;

-- P10. Repasses não pagos e transações repassadas por status atual
select count(*) filter (where paid_at is null) as nao_pagos,
       sum(fee_amount_cents) filter (where paid_at is null) / 100.0 as taxa_nao_paga
from {{ source('raw', 'settlements') }};

-- P11. Dinheiro em FLOAT
select sum(amount_cents / 100) as soma_float, sum(amount_cents) / 100.0 as soma_exata
from {{ source('raw', 'transactions') }};
