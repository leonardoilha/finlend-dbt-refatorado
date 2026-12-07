/*
    fct_transaction_status_history
    Grão: um intervalo de status por transação: uma linha por (transaction_id, status,
    valid_from_utc). Reentregas do mesmo evento viram uma linha só. Exclui transações de teste.

    Janela temporal
    ---------------
    - valid_from = updated_at do evento (quando o status mudou, não quando chegou).
    - valid_to   = updated_at do próximo evento da mesma transação, na ordem
                   (updated_at, precedência do status). Nulo na linha atual.
    - Intervalo meio aberto [valid_from, valid_to): um instante cai em uma única linha.
      Status em um instante X: valid_from_utc <= X and (valid_to_utc > X or valid_to_utc is null).

    Execução incremental
    --------------------
    O valid_to de uma linha depende do evento seguinte. Um evento novo, ou um evento antigo
    que chega fora de ordem (153 casos no lote 1), muda linhas já gravadas. Por isso, para cada
    transação com evento novo (marca d'água em _ingested_at, como em fct_transactions), todas
    as linhas dela são recalculadas: eventos salvos em {{ this }} + eventos novos, deduplicados
    e com o lead() refeito. Como eventos nunca somem, merge pela chave do intervalo basta:
    linhas existentes são atualizadas (valid_to) e linhas novas são inseridas.
    Decisão: docs/adr/0012-historico-de-status-com-valid-from-valid-to.md.
*/
{{
    config(
        materialized='incremental'
        , unique_key=['transaction_id', 'status', 'valid_from_utc']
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
    -- Marca d'água. No full refresh não há estado salvo e a janela começa em 1900.
    watermarks as (
        {%- if is_incremental() %}
        select
            {{ subtract_hours("coalesce(max(_last_ingested_at), timestamp '1900-01-01')", lookback) }} as event_watermark
        from {{ this }}
        {%- else %}
        select timestamp '1900-01-01' as event_watermark
        {%- endif %}
    )

    , status_events as (
        select *
        from {{ ref('stg_transactions__status_events') }}
        where not is_test
    )

    , new_events as (
        select
            transaction_id
            , merchant_id
            , status
            , status_rank
            , status_changed_at_utc as valid_from_utc
            , _ingested_at as _first_ingested_at
            , _ingested_at as _last_ingested_at
        from status_events
        where _ingested_at > (select event_watermark from watermarks)
    )

    {%- if is_incremental() %}

    , affected_transactions as (
        select distinct transaction_id
        from new_events
    )

    , existing_events as (
        select
            transaction_id
            , merchant_id
            , status
            , {{ status_rank('status') }} as status_rank
            , valid_from_utc
            , _first_ingested_at
            , _last_ingested_at
        from {{ this }}
        where transaction_id in (select transaction_id from affected_transactions)
    )
    {%- endif %}

    , all_events as (
        select *
        from new_events
        {%- if is_incremental() %}

        union all

        select *
        from existing_events
        {%- endif %}
    )

    -- Uma linha por evento distinto: reentregas (mesmo status e mesmo updated_at) somem aqui.
    , deduplicated as (
        select
            transaction_id
            , status
            , status_rank
            , valid_from_utc
            , min(merchant_id) as merchant_id
            , min(_first_ingested_at) as _first_ingested_at
            , max(_last_ingested_at) as _last_ingested_at
        from all_events
        group by
            transaction_id
            , status
            , status_rank
            , valid_from_utc
    )

    , intervals as (
        select
            *
            , lead(valid_from_utc) over (
                partition by transaction_id
                order by valid_from_utc, status_rank
            ) as valid_to_utc
            , row_number() over (
                partition by transaction_id
                order by valid_from_utc, status_rank
            ) as status_sequence
        from deduplicated
    )

    , final as (
        select
            {{ dbt.hash(dbt.concat(['transaction_id', "'|'", 'status', "'|'", dbt.safe_cast('valid_from_utc', dbt.type_string())])) }} as status_interval_id
            , transaction_id
            , merchant_id
            , status_sequence
            , status
            , valid_from_utc
            , valid_to_utc
            , {{ to_business_tz('valid_from_utc') }} as valid_from_brt
            , {{ to_business_tz('valid_to_utc') }} as valid_to_brt
            , {{ to_business_date('valid_from_utc') }} as valid_from_date_brt
            , valid_to_utc is null as is_current
            , _first_ingested_at
            , _last_ingested_at
        from intervals
    )

select *
from final
