/*
    Grão: um merchant (estado atual).
    A fonte é sobrescrita a cada carga e não guarda histórico.
*/
with
    source as (
        select *
        from {{ source('raw', 'merchants') }}
    )

    , renamed as (
        select
            id as merchant_id
            , trim(trade_name) as trade_name
            , trim(legal_name) as legal_name
            , mcc_code
            , updated_at as merchant_updated_at_utc
        from source
    )

select *
from renamed
