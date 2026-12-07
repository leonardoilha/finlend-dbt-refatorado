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
