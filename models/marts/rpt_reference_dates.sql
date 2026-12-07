/*
    Grão: uma única linha. "Relógio" oficial para perguntas relativas.
    Pelo enunciado, "agora" = maior _ingested_at de raw.transactions, interpretado em Brasília.
    O agente consulta esta tabela (via camada semântica) antes de traduzir "hoje",
    "última semana", "último mês" e "este trimestre" em datas explícitas.
    Ver docs/adr/0005-datas-de-negocio-em-brasilia.md.
*/
with
    transactions as (
        select _ingested_at
        from {{ source('raw', 'transactions') }}
    )

    , as_of as (
        select max(_ingested_at) as as_of_utc
        from transactions
    )

    , local_time as (
        select
            as_of_utc
            , {{ to_business_tz('as_of_utc') }} as as_of_brt
            , {{ to_business_date('as_of_utc') }} as today_brt
        from as_of
    )

    , final as (
        select
            1 as reference_id
            , as_of_utc
            , as_of_brt
            , today_brt
            -- semana: segunda a domingo; "última semana" = semana completa anterior
            , {{ period_start('week', 'today_brt') }} as current_week_start
            , cast({{ period_start('week', 'today_brt') }} - interval 7 day as date) as previous_week_start
            , cast({{ period_start('week', 'today_brt') }} - interval 1 day as date) as previous_week_end
            -- mês: "último mês" = mês-calendário completo anterior
            , {{ period_start('month', 'today_brt') }} as current_month_start
            , cast({{ period_start('month', 'today_brt') }} - interval 1 month as date) as previous_month_start
            , cast({{ period_start('month', 'today_brt') }} - interval 1 day as date) as previous_month_end
            -- trimestre: "este trimestre" = do início do trimestre até hoje
            , {{ period_start('quarter', 'today_brt') }} as current_quarter_start
        from local_time
    )

select *
from final
