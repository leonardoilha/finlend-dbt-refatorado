/*
    fct_transaction_status_history
    Grão: um intervalo de status por transação: uma linha por status_interval_id
    (transaction_id, status, valid_from). Exclui transações de teste. Incremental.

    Tradução de int_transaction_status_history para o negócio: tempos em Brasília (*_brt) e
    partição pelo dia de negócio. O estado em UTC e a lógica dos intervalos ficam na int
    (camada prata → ouro, ADR-0019; intervalos: ADR-0012).

    Execução incremental
    --------------------
    Quando chega um evento novo, a int regrava todas as linhas da transação (o valid_to da
    linha anterior muda). A linha anterior não ganha _last_ingested_at novo, então o filtro
    não pode ser por linha: pega as transações que têm alguma linha acima da marca d'água e
    traduz todas as linhas delas. Cada linha do fato é função pura da linha da int, então a
    invariante incremental == full refresh se mantém.
*/
{{
    config(
        materialized='incremental'
        , unique_key='status_interval_id'
        , incremental_strategy=('merge' if target.type == 'bigquery' else 'delete+insert')
        , on_schema_change='fail'
        , partition_by=(
            {'field': 'valid_from_date_brt', 'data_type': 'date', 'granularity': 'day'}
            if target.type == 'bigquery' else none
        )
        , cluster_by=(['transaction_id'] if target.type == 'bigquery' else none)
    )
}}

{%- set lookback = var('incremental_lookback_hours') %}

with
    -- Marca d'água: o último evento já traduzido para o fato.
    watermarks as (
        {%- if is_incremental() %}
        select
            {{ subtract_hours("coalesce(max(_last_ingested_at), timestamp '1900-01-01')", lookback) }} as watermark
        from {{ this }}
        {%- else %}
        select timestamp '1900-01-01' as watermark
        {%- endif %}
    )

    , status_intervals as (
        select *
        from {{ ref('int_transaction_status_history') }}
    )

    , affected_transactions as (
        select distinct transaction_id
        from status_intervals
        where _last_ingested_at > (select watermark from watermarks)
    )

    , final as (
        select
            status_intervals.status_interval_id
            , status_intervals.transaction_id
            , status_intervals.merchant_id
            , status_intervals.status_sequence
            , status_intervals.status
            , {{ to_business_tz('status_intervals.valid_from_utc') }} as valid_from_brt
            , {{ to_business_tz('status_intervals.valid_to_utc') }} as valid_to_brt
            , {{ to_business_date('status_intervals.valid_from_utc') }} as valid_from_date_brt
            , status_intervals.is_current
            , status_intervals._first_ingested_at
            , status_intervals._last_ingested_at
        from status_intervals
        inner join affected_transactions
            on status_intervals.transaction_id = affected_transactions.transaction_id
    )

select *
from final
