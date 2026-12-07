#!/usr/bin/env bash
# Roda as 5 perguntas da Parte 3 na camada semântica (MetricFlow) e salva, para cada uma,
# o comando, o SQL gerado (--explain) e o resultado em resultados/.
# Pré-requisito: lote carregado e `dbt build` executado (as datas abaixo são do lote 1,
# obtidas da própria camada semântica no passo 0).
set -euo pipefail
cd "$(dirname "$0")/.."
export DBT_PROFILES_DIR="${DBT_PROFILES_DIR:-.}"
mkdir -p resultados

rodar () {
  local nome="$1"; local args="$2"
  local arq="resultados/${nome}.md"
  {
    echo "# ${nome}"
    echo
    echo '```bash'
    echo "mf query ${args}"
    echo '```'
    echo
    echo "## SQL gerado"
    echo
    echo '```sql'
    eval "mf query ${args} --explain" 2>/dev/null | sed -n '/^SELECT\|^WITH\|^--/,$p'
    echo '```'
    echo
    echo "## Resultado"
    echo
    echo '```'
    eval "mf query ${args}" 2>/dev/null | sed -n '/^[a-z_ ]*__\|^[a-z_]* \{2,\}\|^-/,$p'
    echo '```'
  } > "$arq"
  echo "gerado $arq"
}

# 0. Relógio: "agora" e limites de período (Brasília).
rodar 0_relogio "--group-by reference__as_of_brt,reference__today_brt,reference__previous_week_start,reference__previous_week_end,reference__previous_month_start,reference__previous_month_end,reference__current_quarter_start"

# 1. Volume Pix do merchant X (M002) no último mês (outubro/2026, mês-calendário anterior).
rodar 1_pix_merchant_ultimo_mes "--metrics captured_transactions,captured_tpv_brl --group-by merchant,merchant__trade_name --where \"{{ Entity('merchant') }} = 'M002' AND {{ Dimension('transaction__payment_method') }} = 'pix'\" --start-time 2026-10-01 --end-time 2026-10-31"

# 2. Taxa de chargeback por merchant neste trimestre (01/10 a 20/11), pela regra oficial
#    (ADR-0020): chargebacks registrados no período sobre vendas do período, como medem as
#    bandeiras. O corte > 2% é aplicado sobre o resultado (ver SEMANTIC_NOTES.md: o filtro de
#    métrica do MetricFlow ignora o intervalo de tempo).
rodar 2_chargeback_trimestre "--metrics chargeback_rate,chargebacks_registered,captured_transactions --group-by merchant,merchant__trade_name --start-time 2026-10-01 --end-time 2026-11-20 --order -chargeback_rate,merchant"
# 2b. Métrica secundária: coorte das vendas do trimestre (qualidade das vendas; coortes
#     recentes ainda vão subir).
rodar 2b_chargeback_trimestre_por_coorte "--metrics chargeback_rate_by_cohort,chargeback_transactions_by_cohort,captured_transactions --group-by merchant,merchant__trade_name --start-time 2026-10-01 --end-time 2026-11-20 --order -chargeback_rate_by_cohort,merchant"

# 3. Receita de taxas na última semana (segunda 09/11 a domingo 15/11).
rodar 3_taxas_ultima_semana "--metrics fee_revenue_brl,settlement_count --start-time 2026-11-09 --end-time 2026-11-15"

# 4. Estornos hoje até agora (20/11, pelo momento do estorno).
rodar 4_estornos_hoje "--metrics refunded_transactions --group-by metric_time__day --start-time 2026-11-20 --end-time 2026-11-20"

# 5. Clientes únicos no trimestre: total e por merchant (contagem distinta, não somar).
rodar 5a_clientes_unicos_trimestre "--metrics unique_customers --start-time 2026-10-01 --end-time 2026-11-20"
rodar 5b_clientes_unicos_por_merchant "--metrics unique_customers --group-by merchant,merchant__trade_name --start-time 2026-10-01 --end-time 2026-11-20 --order merchant"
