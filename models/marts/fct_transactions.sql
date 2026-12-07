/*
  fct_transactions
  Grão: uma linha por transação (transaction_id), no estado mais recente conhecido.
  Exclui transações de teste. Modelo fato principal; incremental.

  Como funciona
  -------------
  O estado de uma transação é uma "dobra" dos seus eventos de status com agregações
  associativas e idempotentes:
    - atributos imutáveis (merchant, cliente, valor, created_at): min()
    - status atual: arg_max(status, (updated_at, precedência))  -> ordena por updated_at,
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
     e regravado (delete+insert no DuckDB; MERGE no BigQuery) pela chave transaction_id.

  A janela é sobre _ingested_at, não sobre created_at: uma linha atrasada (created_at de
  dias atrás) entra normalmente porque o _ingested_at dela é novo.
*/
{{
    config(
        materialized='incremental',
        unique_key='transaction_id',
        incremental_strategy=('merge' if target.type == 'bigquery' else 'delete+insert'),
        on_schema_change='fail',
        partition_by=({'field': 'created_date_brt', 'data_type': 'date', 'granularity': 'day'}
                      if target.type == 'bigquery' else none),
        cluster_by=(['merchant_id', 'payment_method', 'current_status']
                    if target.type == 'bigquery' else none),
    )
}}

{%- set lookback = var('incremental_lookback_hours') %}
{%- set status_cols = ['authorized', 'captured', 'failed', 'refunded', 'chargeback'] %}

with

{% if is_incremental() %}
watermarks as (
    select
        coalesce(max(_last_ingested_at), timestamp '1900-01-01')
            - interval '{{ lookback }} hours' as tx_watermark,
        coalesce(max(_settlement_ingested_at), timestamp '1900-01-01')
            - interval '{{ lookback }} hours' as settlement_watermark
    from {{ this }}
),
{% endif %}

new_events as (
    select *
    from {{ ref('stg_transactions__status_events') }}
    where not is_test
    {% if is_incremental() %}
      and _ingested_at > (select tx_watermark from watermarks)
    {% endif %}
),

-- Estado parcial calculado só com os eventos novos (mesmo formato do estado salvo).
new_partials as (
    select
        transaction_id,
        min(merchant_id)            as merchant_id,
        min(customer_id)            as customer_id,
        min(payment_method)         as payment_method,
        min(acquirer)               as acquirer,
        min(card_brand)             as card_brand,
        min(installments)           as installments,
        min(amount_cents)           as amount_cents,
        min(created_at_utc)         as created_at_utc,
        arg_max(status, struct_pack(t := status_changed_at_utc, r := status_rank))
                                    as current_status,
        max(status_changed_at_utc)  as last_status_changed_at_utc,
        {%- for s in status_cols %}
        min(case when status = '{{ s }}' then status_changed_at_utc end) as {{ s }}_at_utc,
        {%- endfor %}
        min(_ingested_at)           as _first_ingested_at,
        max(_ingested_at)           as _last_ingested_at
    from new_events
    group by transaction_id
),

{% if is_incremental() %}
affected_transactions as (
    select transaction_id from new_partials
    union
    select transaction_id
    from {{ ref('stg_settlement_transactions') }}
    where _ingested_at > (select settlement_watermark from watermarks)
),

existing_partials as (
    select
        transaction_id,
        merchant_id,
        customer_id,
        payment_method,
        acquirer,
        card_brand,
        installments,
        amount_cents,
        created_at_utc,
        current_status,
        last_status_changed_at_utc,
        {%- for s in status_cols %}
        {{ s }}_at_utc,
        {%- endfor %}
        _first_ingested_at,
        _last_ingested_at
    from {{ this }}
    where transaction_id in (select transaction_id from affected_transactions)
),
{% endif %}

all_partials as (
    select * from new_partials
    {% if is_incremental() %}
    union all
    select * from existing_partials
    {% endif %}
),

-- Combina estados parciais. Mesmas funções da etapa anterior: associativas e idempotentes.
combined as (
    select
        transaction_id,
        min(merchant_id)            as merchant_id,
        min(customer_id)            as customer_id,
        min(payment_method)         as payment_method,
        min(acquirer)               as acquirer,
        min(card_brand)             as card_brand,
        min(installments)           as installments,
        min(amount_cents)           as amount_cents,
        min(created_at_utc)         as created_at_utc,
        arg_max(
            current_status,
            struct_pack(t := last_status_changed_at_utc, r := {{ status_rank('current_status') }})
        )                           as current_status,
        max(last_status_changed_at_utc) as last_status_changed_at_utc,
        {%- for s in status_cols %}
        min({{ s }}_at_utc)         as {{ s }}_at_utc,
        {%- endfor %}
        min(_first_ingested_at)     as _first_ingested_at,
        max(_last_ingested_at)      as _last_ingested_at
    from all_partials
    group by transaction_id
),

-- Repasse da transação. Busca na ponte inteira: o repasse pode ter chegado ANTES da
-- transação (no lote 1 há 17 transações cujo repasse chega antes delas).
settlement_links as (
    select
        transaction_id,
        settlement_id,
        settlement_date,
        _ingested_at as _settlement_ingested_at
    from {{ ref('stg_settlement_transactions') }}
    {% if is_incremental() %}
    where transaction_id in (select transaction_id from combined)
    {% endif %}
)

select
    c.transaction_id,
    c.merchant_id,
    c.customer_id,
    c.payment_method,
    c.acquirer,
    c.card_brand,
    c.installments,

    c.amount_cents,
    {{ cents_to_brl('c.amount_cents') }}                    as amount_brl,

    c.current_status,
    c.captured_at_utc is not null                           as is_captured,
    c.current_status = 'refunded'                           as is_refunded,
    c.current_status = 'chargeback'                         as is_chargeback,

    -- Valores monetários por estado atual (estorno/chargeback considerados integrais:
    -- a fonte não traz valor parcial).
    case when c.captured_at_utc is not null then c.amount_cents else 0 end
                                                            as captured_amount_cents,
    case when c.current_status in ('refunded', 'chargeback') then c.amount_cents else 0 end
                                                            as reversed_amount_cents,
    case when c.current_status = 'captured' then c.amount_cents else 0 end
                                                            as net_amount_cents,
    {{ cents_to_brl("case when c.current_status = 'captured' then c.amount_cents else 0 end") }}
                                                            as net_amount_brl,

    -- Tempo: UTC (fonte) e horário de Brasília (negócio).
    c.created_at_utc,
    {{ to_business_tz('c.created_at_utc') }}                as created_at_brt,
    {{ to_business_date('c.created_at_utc') }}              as created_date_brt,
    {%- for s in status_cols %}
    c.{{ s }}_at_utc,
    {{ to_business_tz('c.' ~ s ~ '_at_utc') }}              as {{ s }}_at_brt,
    {%- endfor %}
    c.last_status_changed_at_utc,

    sl.settlement_id,
    sl.settlement_date,
    sl.settlement_id is not null                            as is_settled,

    c._first_ingested_at,
    c._last_ingested_at,
    sl._settlement_ingested_at
from combined as c
left join settlement_links as sl
    on c.transaction_id = sl.transaction_id
