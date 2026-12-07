/*
    fct_transactions
    Grão: uma linha por transação (transaction_id), no estado mais recente conhecido.
    Exclui transações de teste. Modelo fato principal; incremental.

    Tradução linha a linha de int_transactions para o negócio: datas em Brasília (*_brt),
    valores em reais, flags e a taxa em risco. Não guarda colunas *_utc: o estado em UTC e a
    lógica do incremental ficam em int_transactions (ADR-0015).

    Execução incremental
    --------------------
    Cada linha do fato depende só da linha correspondente de int_transactions. Basta regravar
    as transações cuja linha na int mudou desde a última execução, isto é, com _last_ingested_at
    ou _settlement_ingested_at acima da marca d'água (com o mesmo lookback da int). Por ser uma
    função pura da linha da int, a invariante incremental == full refresh se mantém.

    Limite de partições (ADR-0018)
    ------------------------------
    Com --vars '{limit_merge_days: 35}' (execução de 15 min), o MERGE só toca as partições de
    created_date_brt dos últimos 35 dias e as transações mais antigas ficam para a execução
    diária, que roda sem o limite e com lookback maior (incremental_lookback_hours: 27) para
    reler o que a execução de 15 min deixou passar. 35 = crédito repassa em D+30 e o vínculo
    chega com 30 ou 31 dias (403 repasses com 31 dias nos lotes) + margem para dia útil.
*/
{%- set limit_days = var('limit_merge_days', none) %}
{%- set merge_window_start = subtract_days(business_today(), limit_days) if limit_days else none %}
{#- No BigQuery o destino do MERGE se chama DBT_INTERNAL_DEST; o delete+insert do dbt-duckdb
    (unique_key simples) não dá alias ao destino. #}

{{
    config(
        materialized='incremental'
        , unique_key='transaction_id'
        , incremental_strategy=('merge' if target.type == 'bigquery' else 'delete+insert')
        , on_schema_change='fail'
        , incremental_predicates=(
            [('DBT_INTERNAL_DEST.' if target.type == 'bigquery' else '') ~ 'created_date_brt >= ' ~ merge_window_start]
            if merge_window_start else none
        )
        , partition_by=(
            {'field': 'created_date_brt', 'data_type': 'date', 'granularity': 'day'}
            if target.type == 'bigquery' else none
        )
        , cluster_by=(
            ['merchant_id', 'payment_method', 'current_status']
            if target.type == 'bigquery' else none
        )
    )
}}

{%- set lookback = var('incremental_lookback_hours') %}
{%- set status_cols = ['authorized', 'captured', 'failed', 'refunded', 'chargeback'] %}

with
    -- Marca d'água: a última mudança (evento ou repasse) já traduzida para o fato.
    watermarks as (
        {%- if is_incremental() %}
        select
            {{ subtract_hours("coalesce(max(greatest(_last_ingested_at, coalesce(_settlement_ingested_at, timestamp '1900-01-01'))), timestamp '1900-01-01')", lookback) }} as watermark
        from {{ this }}
        {%- else %}
        select timestamp '1900-01-01' as watermark
        {%- endif %}
    )

    , transactions as (
        select *
        from {{ ref('int_transactions') }}
        {%- if is_incremental() %}
        where (
            _last_ingested_at > (select watermark from watermarks)
            or _settlement_ingested_at > (select watermark from watermarks)
        )
        {%- if merge_window_start %}
            -- Fora da janela: fica para a execução diária. Sem este filtro, o MERGE limitado
            -- inseriria de novo a linha antiga (duplicada), porque não a encontraria no destino.
            and {{ to_business_date('created_at_utc') }} >= {{ merge_window_start }}
        {%- endif %}
        {%- endif %}
    )

    -- Data (Brasília) do estorno ou chargeback que define o status atual.
    , reversals as (
        select
            transactions.*
            , {{ to_business_date(
                "case
                    when transactions.current_status = 'refunded' then transactions.refunded_at_utc
                    when transactions.current_status = 'chargeback' then transactions.chargeback_at_utc
                end"
            ) }} as reversed_date_brt
        from transactions
    )

    , final as (
        select
            transaction_id
            , merchant_id
            , customer_id
            , payment_method
            , acquirer
            , card_brand
            , installments

            , amount_cents
            , {{ cents_to_brl('amount_cents') }} as amount_brl

            , current_status
            , captured_at_utc is not null as is_captured
            , current_status = 'refunded' as is_refunded
            , current_status = 'chargeback' as is_chargeback

            -- Valores monetários por estado atual (estorno e chargeback considerados
            -- integrais: a fonte não traz valor parcial).
            , case
                when captured_at_utc is not null then amount_cents
                else 0
            end as captured_amount_cents
            , case
                when current_status in ('refunded', 'chargeback') then amount_cents
                else 0
            end as reversed_amount_cents
            , case
                when current_status = 'captured' then amount_cents
                else 0
            end as net_amount_cents
            , {{ cents_to_brl("case when current_status = 'captured' then amount_cents else 0 end") }} as net_amount_brl

            -- Tempo de negócio (Brasília). O UTC da fonte fica em int_transactions.
            , {{ to_business_tz('created_at_utc') }} as created_at_brt
            , {{ to_business_date('created_at_utc') }} as created_date_brt
            {%- for s in status_cols %}
            , {{ to_business_tz(s ~ '_at_utc') }} as {{ s }}_at_brt
            {%- endfor %}
            , {{ to_business_tz('last_status_changed_at_utc') }} as last_status_changed_at_brt

            , settlement_id
            , settlement_date
            , settlement_id is not null as is_settled

            -- Estorno ou chargeback em relação à data do repasse (ADR-0014). Mesmo dia fica
            -- fora dos dois: settlement_date não tem hora e a ordem é desconhecida.
            , coalesce(reversed_date_brt < settlement_date, false) as is_reversed_before_settlement
            , coalesce(reversed_date_brt > settlement_date, false) as is_reversed_after_settlement
            -- Estimativa: parte da taxa do repasse proporcional ao valor da venda, só para
            -- vendas desfeitas antes ou depois do repasse. Soma por repasse <= taxa do repasse.
            , case
                when reversed_date_brt <> settlement_date
                    then cast({{ safe_divide('amount_cents * settlement_fee_amount_cents', 'settlement_gross_amount_cents') }} / 100 as {{ estimate_decimal_type() }})
                else 0
            end as fee_at_risk_brl

            -- Controle do pipeline (UTC, como na fonte).
            , _first_ingested_at
            , _last_ingested_at
            , _settlement_ingested_at
        from reversals
    )

select *
from final
