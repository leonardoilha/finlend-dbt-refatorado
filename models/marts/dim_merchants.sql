/*
    Grão: um merchant, estado atual (SCD tipo 1).
    O nome fantasia muda (no lote 2, 3 merchants ganham o sufixo "Express"). Por isso o nome
    NÃO é copiado para o fato incremental: lá ele ficaria congelado no valor da época da
    carga e quebraria a equivalência com o full refresh. O nome é sempre buscado aqui.
    Ver docs/adr/0010-historico-de-merchants.md.
    Camada ouro (ADR-0019): lê int_merchants e mostra a data de atualização em Brasília.
*/
with
    merchants as (
        select *
        from {{ ref('int_merchants') }}
    )

    , final as (
        select
            merchant_id
            , trade_name
            , legal_name
            , mcc_code
            , {{ to_business_tz('merchant_updated_at_utc') }} as merchant_updated_at_brt
        from merchants
    )

select *
from final
