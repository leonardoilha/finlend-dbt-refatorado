/*
    Grão: uma linha por ENTREGA de evento de status em raw.transactions (igual à fonte).

    Não deduplica aqui de propósito. O fato fct_transactions consolida os eventos com
    agregações idempotentes (min, max, arg_max), então reentregas não alteram o resultado.
    Assim o staging continua sendo um filtro simples sobre a fonte, e o modelo incremental
    pode aplicar a marca d'água em _ingested_at direto na partição raw (no BigQuery, raw
    particionada por date(_ingested_at)). Ver docs/adr/0006-incremental-por-ingested-at.md.
*/
with
    source as (
        select *
        from {{ source('raw', 'transactions') }}
    )

    , renamed as (
        select
            transaction_id
            , merchant_id
            , customer_id
            , cast(amount_cents as bigint) as amount_cents
            , lower(status) as status
            , {{ status_rank('lower(status)') }} as status_rank
            , lower(payment_method) as payment_method
            , created_at as created_at_utc
            , updated_at as status_changed_at_utc
            , json_extract_string(metadata, '$.acquirer') as acquirer
            , json_extract_string(metadata, '$.card_brand') as card_brand
            , cast(json_extract_string(metadata, '$.installments') as integer) as installments
            , lower(status) = 'test' as is_test
            , _ingested_at
        from source
    )

select *
from renamed
