/*
    fct_transactions
    Grão: uma linha por transação (transaction_id), no estado mais recente conhecido.
    Exclui transações de teste. Modelo fato principal; incremental.

    Como funciona
    -------------
    O estado de uma transação é uma "dobra" dos seus eventos de status com agregações
    associativas e idempotentes:
        - atributos imutáveis (merchant, cliente, valor, created_at): min()
        - status atual: arg_max_by(status, [updated_at, precedência]) -> ordena por updated_at,
          nunca pela ordem de chegada
        - momento de cada status (captured_at, refunded_at...): min(updated_at) filtrado
        - _last_ingested_at: max(_ingested_at)

    Por serem associativas, dobrar (estado já salvo + eventos novos) dá exatamente o mesmo
    resultado que dobrar todos os eventos desde o início. Por serem idempotentes, reler um
    evento (reentrega do ingestor ou sobreposição da janela) não muda nada. É isso que garante
    a invariante incremental == full refresh (provada por scripts/provar_invariante.py).

    Execução incremental
    --------------------
    1. Eventos novos: _ingested_at > max(_last_ingested_at) salvo - lookback.
    2. Transações afetadas = as que têm eventos novos + as que ganharam repasse novo
       (stg_settlement_transactions._ingested_at > max(_settlement_ingested_at) - lookback).
    3. O estado salvo dessas transações é lido de {{ this }}, combinado com os eventos novos
       e regravado (delete+insert no DuckDB; merge no BigQuery) pela chave transaction_id.

    A janela é sobre _ingested_at, não sobre created_at: uma linha atrasada (created_at de
    dias atrás) entra normalmente porque o _ingested_at dela é novo.
    Decisões: docs/adr/0003-grao-e-status-atual-por-updated-at.md e
    docs/adr/0006-incremental-por-ingested-at.md.
*/
{{
    config(
        materialized='incremental'
        , unique_key='transaction_id'
        , incremental_strategy=('merge' if target.type == 'bigquery' else 'delete+insert')
        , on_schema_change='fail'
        , partition_by=(
            {'field': 'created_date_brt', 'data_type': 'date', 'granularity': 'day'}
            if target.type == 'bigquery' else none
        )
        , cluster_by=(
            ['merchant_id', 'payment_method', 'current_status']
            if target.type == 'bigquery' else none
        )
    )
}}

{%- set lookback = var('incremental_lookback_hours') %}
{%- set status_cols = ['authorized', 'captured', 'failed', 'refunded', 'chargeback'] %}

with
    -- Marcas d'água. No full refresh não há estado salvo e a janela começa em 1900.
    watermarks as (
        {%- if is_incremental() %}
        select
            {{ subtract_hours("coalesce(max(_last_ingested_at), timestamp '1900-01-01')", lookback) }} as tx_watermark
            , {{ subtract_hours("coalesce(max(_settlement_ingested_at), timestamp '1900-01-01')", lookback) }} as settlement_watermark
        from {{ this }}
        {%- else %}
        select
            timestamp '1900-01-01' as tx_watermark
            , timestamp '1900-01-01' as settlement_watermark
        {%- endif %}
    )

    , status_events as (
        select *
        from {{ ref('stg_transactions__status_events') }}
    )

    , settlement_transactions as (
        select *
        from {{ ref('stg_settlement_transactions') }}
    )

    , settlements as (
        select
            settlement_id
            , gross_amount_cents
            , fee_amount_cents
        from {{ ref('stg_settlements') }}
    )

    , new_events as (
        select *
        from status_events
        where not is_test
            and _ingested_at > (select tx_watermark from watermarks)
    )

    -- Estado parcial calculado só com os eventos novos (mesmo formato do estado salvo).
    , new_partials as (
        select
            transaction_id
            , min(merchant_id) as merchant_id
            , min(customer_id) as customer_id
            , min(payment_method) as payment_method
            , min(acquirer) as acquirer
            , min(card_brand) as card_brand
            , min(installments) as installments
            , min(amount_cents) as amount_cents
            , min(created_at_utc) as created_at_utc
            , {{ arg_max_by('status', ['status_changed_at_utc', 'status_rank']) }} as current_status
            , max(status_changed_at_utc) as last_status_changed_at_utc
            {%- for s in status_cols %}
            , min(case when status = '{{ s }}' then status_changed_at_utc end) as {{ s }}_at_utc
            {%- endfor %}
            , min(_ingested_at) as _first_ingested_at
            , max(_ingested_at) as _last_ingested_at
        from new_events
        group by transaction_id
    )

    {%- if is_incremental() %}

    , affected_transactions as (
        select transaction_id
        from new_partials

        union distinct

        select transaction_id
        from settlement_transactions
        where _ingested_at > (select settlement_watermark from watermarks)
    )

    , existing_partials as (
        select
            transaction_id
            , merchant_id
            , customer_id
            , payment_method
            , acquirer
            , card_brand
            , installments
            , amount_cents
            , created_at_utc
            , current_status
            , last_status_changed_at_utc
            {%- for s in status_cols %}
            , {{ s }}_at_utc
            {%- endfor %}
            , _first_ingested_at
            , _last_ingested_at
        from {{ this }}
        where transaction_id in (select transaction_id from affected_transactions)
    )
    {%- endif %}

    , all_partials as (
        select *
        from new_partials
        {%- if is_incremental() %}

        union all

        select *
        from existing_partials
        {%- endif %}
    )

    -- Combina estados parciais. Mesmas funções da etapa anterior: associativas e idempotentes.
    , combined as (
        select
            transaction_id
            , min(merchant_id) as merchant_id
            , min(customer_id) as customer_id
            , min(payment_method) as payment_method
            , min(acquirer) as acquirer
            , min(card_brand) as card_brand
            , min(installments) as installments
            , min(amount_cents) as amount_cents
            , min(created_at_utc) as created_at_utc
            , {{ arg_max_by('current_status', ['last_status_changed_at_utc', status_rank('current_status')]) }} as current_status
            , max(last_status_changed_at_utc) as last_status_changed_at_utc
            {%- for s in status_cols %}
            , min({{ s }}_at_utc) as {{ s }}_at_utc
            {%- endfor %}
            , min(_first_ingested_at) as _first_ingested_at
            , max(_last_ingested_at) as _last_ingested_at
        from all_partials
        group by transaction_id
    )

    -- Repasse da transação. Busca na ponte inteira: o repasse pode ter chegado ANTES da
    -- transação (no lote 1 há 17 transações cujo repasse chega antes delas).
    -- Bruto e taxa do repasse entram só para estimar a taxa em risco (ADR-0014). A taxa em
    -- si NÃO vira coluna do fato: repetida por transação, voltaria o fan-out do legado.
    , settlement_links as (
        select
            settlement_transactions.transaction_id
            , settlement_transactions.settlement_id
            , settlement_transactions.settlement_date
            , settlements.gross_amount_cents as settlement_gross_amount_cents
            , settlements.fee_amount_cents as settlement_fee_amount_cents
            , settlement_transactions._ingested_at as _settlement_ingested_at
        from settlement_transactions
        inner join settlements
            on settlement_transactions.settlement_id = settlements.settlement_id
        {%- if is_incremental() %}
        where settlement_transactions.transaction_id in (select transaction_id from combined)
        {%- endif %}
    )

    -- Momento do estorno ou chargeback que define o status atual, e sua data em Brasília.
    , reversals as (
        select
            combined.*
            , case
                when combined.current_status = 'refunded' then combined.refunded_at_utc
                when combined.current_status = 'chargeback' then combined.chargeback_at_utc
            end as reversed_at_utc
        from combined
    )

    , final as (
        select
            reversals.transaction_id
            , reversals.merchant_id
            , reversals.customer_id
            , reversals.payment_method
            , reversals.acquirer
            , reversals.card_brand
            , reversals.installments

            , reversals.amount_cents
            , {{ cents_to_brl('reversals.amount_cents') }} as amount_brl

            , reversals.current_status
            , reversals.captured_at_utc is not null as is_captured
            , reversals.current_status = 'refunded' as is_refunded
            , reversals.current_status = 'chargeback' as is_chargeback

            -- Valores monetários por estado atual (estorno e chargeback considerados
            -- integrais: a fonte não traz valor parcial).
            , case
                when reversals.captured_at_utc is not null then reversals.amount_cents
                else 0
            end as captured_amount_cents
            , case
                when reversals.current_status in ('refunded', 'chargeback') then reversals.amount_cents
                else 0
            end as reversed_amount_cents
            , case
                when reversals.current_status = 'captured' then reversals.amount_cents
                else 0
            end as net_amount_cents
            , {{ cents_to_brl("case when reversals.current_status = 'captured' then reversals.amount_cents else 0 end") }} as net_amount_brl

            -- Tempo: UTC (fonte) e horário de Brasília (negócio).
            , reversals.created_at_utc
            , {{ to_business_tz('reversals.created_at_utc') }} as created_at_brt
            , {{ to_business_date('reversals.created_at_utc') }} as created_date_brt
            {%- for s in status_cols %}
            , reversals.{{ s }}_at_utc
            , {{ to_business_tz('reversals.' ~ s ~ '_at_utc') }} as {{ s }}_at_brt
            {%- endfor %}
            , reversals.last_status_changed_at_utc

            , settlement_links.settlement_id
            , settlement_links.settlement_date
            , settlement_links.settlement_id is not null as is_settled

            -- Estorno ou chargeback em relação à data do repasse (ADR-0014). Mesmo dia fica
            -- fora dos dois: settlement_date não tem hora e a ordem é desconhecida.
            , coalesce(
                {{ to_business_date('reversals.reversed_at_utc') }} < settlement_links.settlement_date
                , false
            ) as is_reversed_before_settlement
            , coalesce(
                {{ to_business_date('reversals.reversed_at_utc') }} > settlement_links.settlement_date
                , false
            ) as is_reversed_after_settlement
            -- Estimativa: parte da taxa do repasse proporcional ao valor da venda, só para
            -- vendas desfeitas antes ou depois do repasse. Soma por repasse <= taxa do repasse.
            , case
                when {{ to_business_date('reversals.reversed_at_utc') }} <> settlement_links.settlement_date
                    then {{ safe_divide('reversals.amount_cents * settlement_links.settlement_fee_amount_cents', 'settlement_links.settlement_gross_amount_cents') }} / 100
                else 0
            end as fee_at_risk_brl

            , reversals._first_ingested_at
            , reversals._last_ingested_at
            , settlement_links._settlement_ingested_at
        from reversals
        left join settlement_links
            on reversals.transaction_id = settlement_links.transaction_id
    )

select *
from final
