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

{#
  Centavos (INT) para reais com precisão decimal. No BigQuery: NUMERIC.
  No DuckDB, DECIMAL / INTEGER devolve DOUBLE; por isso a conta é feita com * 0.01 (que
  mantém DECIMAL) e o resultado é convertido para DECIMAL(18,2).
#}
{% macro cents_to_brl(column) -%}
    {{ return(adapter.dispatch('cents_to_brl')(column)) }}
{%- endmacro %}

{% macro default__cents_to_brl(column) -%}
    cast(({{ column }}) * 0.01 as decimal(18, 2))
{%- endmacro %}

{% macro bigquery__cents_to_brl(column) -%}
    cast({{ column }} as numeric) / 100
{%- endmacro %}


{#
  Tipo das estimativas em reais com fração de centavo (taxa em risco, ADR-0014). Oito casas
  para que a soma das partes de um repasse não passe da taxa inteira por arredondamento.
#}
{% macro estimate_decimal_type() -%}
    {{ return(adapter.dispatch('estimate_decimal_type')()) }}
{%- endmacro %}

{% macro default__estimate_decimal_type() -%}
    decimal(18, 8)
{%- endmacro %}

{% macro bigquery__estimate_decimal_type() -%}
    numeric
{%- endmacro %}
