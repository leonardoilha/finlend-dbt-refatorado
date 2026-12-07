{#
  Ordem de precedência dos status, usada só como desempate quando dois eventos da mesma
  transação têm o mesmo updated_at. Nos dados isso só acontece com reentregas do mesmo
  status, mas o desempate garante resultado determinístico.
#}
{% macro status_rank(column) -%}
    case {{ column }}
        when 'authorized' then 1
        when 'failed' then 2
        when 'captured' then 2
        when 'refunded' then 3
        when 'chargeback' then 4
        else 0
    end
{%- endmacro %}

{# Centavos (INT) para reais com precisão decimal. No BigQuery: NUMERIC. #}
{% macro cents_to_brl(column) -%}
    {{ return(adapter.dispatch('cents_to_brl')(column)) }}
{%- endmacro %}

{% macro default__cents_to_brl(column) -%}
    cast({{ column }} as decimal(18, 2)) / 100
{%- endmacro %}

{% macro bigquery__cents_to_brl(column) -%}
    cast({{ column }} as numeric) / 100
{%- endmacro %}
