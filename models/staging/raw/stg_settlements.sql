/*
    Grão: um repasse (settlement_id).
    A fonte é append. Deduplicamos por settlement_id ficando com a entrega mais recente,
    para o caso de o repasse ser reenviado quando paid_at for preenchido. Nos lotes 1 e 2
    não há reenvio, mas a regra é barata e evita fan-out silencioso no futuro.
*/
with
    source as (
        select *
        from {{ source('raw', 'settlements') }}
    )

    , ranked as (
        select
            *
            , row_number() over (
                partition by settlement_id
                order by _ingested_at desc, paid_at desc nulls last
            ) as delivery_rank
        from source
    )

    , renamed as (
        select
            settlement_id
            , merchant_id
            , transaction_ids
            , {{ array_size('transaction_ids') }} as transaction_count
            , gross_amount_cents
            , fee_amount_cents
            , net_amount_cents
            , settlement_date
            , paid_at as paid_at_utc
            , _ingested_at
        from ranked
        where delivery_rank = 1
    )

select *
from renamed
