/*
    Grão: um repasse (settlement_id).
    É aqui que mora a receita de taxas da FinLend: fee_amount_cents é do repasse inteiro
    e NÃO deve ser repetido em cada transação (era o fan-out do legado).
    Ver docs/adr/0004-receita-de-taxas-no-grao-do-repasse.md.
*/
{{
    config(
        partition_by=(
            {'field': 'settlement_date', 'data_type': 'date', 'granularity': 'day'}
            if target.type == 'bigquery' else none
        )
        , cluster_by=(['merchant_id'] if target.type == 'bigquery' else none)
    )
}}

with
    settlements as (
        select *
        from {{ ref('stg_settlements') }}
    )

    , final as (
        select
            settlement_id
            , merchant_id
            , settlement_date
            , paid_at_utc
            , {{ to_business_tz('paid_at_utc') }} as paid_at_brt
            , paid_at_utc is not null as is_paid
            , transaction_count
            , gross_amount_cents
            , fee_amount_cents
            , net_amount_cents
            , {{ cents_to_brl('gross_amount_cents') }} as gross_amount_brl
            , {{ cents_to_brl('fee_amount_cents') }} as fee_amount_brl
            , {{ cents_to_brl('net_amount_cents') }} as net_amount_brl
            , round({{ safe_divide('fee_amount_cents', 'gross_amount_cents') }}, 4) as effective_fee_rate
            , _ingested_at
        from settlements
    )

select *
from final
