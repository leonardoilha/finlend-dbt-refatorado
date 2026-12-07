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
*/
{{
    config(
        materialized='incremental'
        , unique_key='transaction_id'
        , incremental_strategy=('merge' if target.type == 'bigquery' else 'delete+insert')
        , on_schema_change='fail'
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
        where _last_ingested_at > (select watermark from watermarks)
            or _settlement_ingested_at > (select watermark from watermarks)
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
                    then {{ safe_divide('amount_cents * settlement_fee_amount_cents', 'settlement_gross_amount_cents') }} / 100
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
