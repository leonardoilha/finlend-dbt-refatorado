/*
    int_reference_clock
    Grão: uma única linha. "Agora" do pipeline pelo enunciado: maior _ingested_at de
    raw.transactions (inclui transações de teste: elas também mostram até onde a carga chegou).
    Camada prata (ADR-0019): rpt_reference_dates traduz para Brasília e calcula os períodos.
*/
with
    status_events as (
        select _ingested_at
        from {{ ref('stg_transactions__status_events') }}
    )

    , final as (
        select
            1 as reference_id
            , max(_ingested_at) as as_of_utc
        from status_events
    )

select *
from final
