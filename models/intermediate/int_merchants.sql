/*
    int_merchants
    Grão: um merchant, estado atual (SCD tipo 1), com os tempos em UTC como na fonte.
    Camada prata (ADR-0019): os marts não leem o staging; dim_merchants traduz esta tabela
    para Brasília. O histórico de nomes fica de fora de propósito (ADR-0010).
*/
with
    merchants as (
        select *
        from {{ ref('stg_merchants') }}
    )

    , final as (
        select
            merchant_id
            , trade_name
            , legal_name
            , mcc_code
            , merchant_updated_at_utc
        from merchants
    )

select *
from final
