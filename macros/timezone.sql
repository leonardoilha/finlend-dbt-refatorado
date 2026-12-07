{#
  Converte um TIMESTAMP em UTC para o horário local de negócio (America/Sao_Paulo),
  devolvendo um timestamp "de parede" sem fuso.

  DuckDB  : (ts AT TIME ZONE 'UTC') AT TIME ZONE 'America/Sao_Paulo'
  BigQuery: DATETIME(ts, 'America/Sao_Paulo')
#}
{% macro to_business_tz(column) -%}
    {{ return(adapter.dispatch('to_business_tz')(column)) }}
{%- endmacro %}

{% macro default__to_business_tz(column) -%}
    (({{ column }} at time zone 'UTC') at time zone '{{ var("business_timezone") }}')
{%- endmacro %}

{% macro bigquery__to_business_tz(column) -%}
    datetime({{ column }}, '{{ var("business_timezone") }}')
{%- endmacro %}


{# Data de negócio (dia em Brasília) a partir de um timestamp UTC. #}
{% macro to_business_date(column) -%}
    cast({{ to_business_tz(column) }} as date)
{%- endmacro %}


{#
  Subtrai N horas de um TIMESTAMP, nos dois dialetos. Usada nas marcas d'água incrementais.
  DuckDB  : ts - interval 3 hour
  BigQuery: timestamp_sub(ts, interval 3 hour)
  O formato antigo, interval '3 hours' (unidade dentro das aspas), só funcionava no DuckDB.
#}
{% macro subtract_hours(column, hours) -%}
    {{ return(adapter.dispatch('subtract_hours')(column, hours)) }}
{%- endmacro %}

{% macro default__subtract_hours(column, hours) -%}
    ({{ column }} - interval {{ hours | int }} hour)
{%- endmacro %}

{% macro bigquery__subtract_hours(column, hours) -%}
    timestamp_sub({{ column }}, interval {{ hours | int }} hour)
{%- endmacro %}


{#
  "Hoje" no fuso de negócio, para limites de janela do MERGE (ADR-0018).
  A var business_today ('AAAA-MM-DD') fixa a data em testes e demonstrações; sem ela, usa o
  relógio do banco. NÃO é o "agora" das perguntas de negócio (esse é rpt_reference_dates).
  DuckDB  : cast(timezone('America/Sao_Paulo', current_timestamp) as date)
  BigQuery: current_date('America/Sao_Paulo')  -- constante: permite poda de partição
#}
{% macro business_today() -%}
    {%- if var('business_today', none) -%}
        date '{{ var("business_today") }}'
    {%- else -%}
        {{ return(adapter.dispatch('business_today')()) }}
    {%- endif -%}
{%- endmacro %}

{% macro default__business_today() -%}
    cast(timezone('{{ var("business_timezone") }}', current_timestamp) as date)
{%- endmacro %}

{% macro bigquery__business_today() -%}
    current_date('{{ var("business_timezone") }}')
{%- endmacro %}


{# Subtrai N dias de uma DATE, nos dois dialetos. #}
{% macro subtract_days(date_expr, days) -%}
    {{ return(adapter.dispatch('subtract_days')(date_expr, days)) }}
{%- endmacro %}

{% macro default__subtract_days(date_expr, days) -%}
    cast({{ date_expr }} - interval {{ days | int }} day as date)
{%- endmacro %}

{% macro bigquery__subtract_days(date_expr, days) -%}
    date_sub({{ date_expr }}, interval {{ days | int }} day)
{%- endmacro %}
