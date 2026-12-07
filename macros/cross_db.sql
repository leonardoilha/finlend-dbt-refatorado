{#
  Macros cross-database (DuckDB e BigQuery). O projeto roda e é testado no DuckDB; a versão
  BigQuery é validada compilando o projeto para o adaptador bigquery (ADR-0013).
#}


{# Texto de um campo JSON. DuckDB: json_extract_string. BigQuery: json_value. #}
{% macro json_text(column, path) -%}
    {{ return(adapter.dispatch('json_text')(column, path)) }}
{%- endmacro %}

{% macro default__json_text(column, path) -%}
    json_extract_string({{ column }}, '{{ path }}')
{%- endmacro %}

{% macro bigquery__json_text(column, path) -%}
    json_value({{ column }}, '{{ path }}')
{%- endmacro %}


{# Tamanho de um array. DuckDB: len. BigQuery: array_length. #}
{% macro array_size(column) -%}
    {{ return(adapter.dispatch('array_size')(column)) }}
{%- endmacro %}

{% macro default__array_size(column) -%}
    len({{ column }})
{%- endmacro %}

{% macro bigquery__array_size(column) -%}
    array_length({{ column }})
{%- endmacro %}


{#
  Explode um array em linhas (usar no from: `from tabela {{ cross_join_unnest(...) }}`).
  DuckDB  : cross join unnest(arr) as unnested(alias)
  BigQuery: cross join unnest(arr) as alias
#}
{% macro cross_join_unnest(array_column, alias) -%}
    {{ return(adapter.dispatch('cross_join_unnest')(array_column, alias)) }}
{%- endmacro %}

{% macro default__cross_join_unnest(array_column, alias) -%}
    cross join unnest({{ array_column }}) as unnested({{ alias }})
{%- endmacro %}

{% macro bigquery__cross_join_unnest(array_column, alias) -%}
    cross join unnest({{ array_column }}) as {{ alias }}
{%- endmacro %}


{#
  Valor de `value` na linha com a maior combinação de `order_columns`, comparadas em ordem
  (a segunda só desempata a primeira). É o "status do evento mais recente" do fct_transactions.
  DuckDB  : arg_max(value, struct_pack(k0 := c0, k1 := c1))
  BigQuery: array_agg(value ignore nulls order by c0 desc, c1 desc limit 1)[safe_offset(0)]
            (BigQuery não ordena structs, por isso o array_agg)
#}
{% macro arg_max_by(value, order_columns) -%}
    {{ return(adapter.dispatch('arg_max_by')(value, order_columns)) }}
{%- endmacro %}

{% macro default__arg_max_by(value, order_columns) -%}
    arg_max(
        {{ value }}
        , struct_pack(
            {%- for column in order_columns %}
            {% if not loop.first %}, {% endif %}k{{ loop.index0 }} := {{ column }}
            {%- endfor %}
        )
    )
{%- endmacro %}

{% macro bigquery__arg_max_by(value, order_columns) -%}
    array_agg(
        {{ value }} ignore nulls
        order by
        {%- for column in order_columns %}
            {% if not loop.first %}, {% endif %}{{ column }} desc
        {%- endfor %}
        limit 1
    )[safe_offset(0)]
{%- endmacro %}


{# Divisão em ponto flutuante que devolve nulo quando o divisor é zero. #}
{% macro safe_divide(numerator, denominator) -%}
    {{ return(adapter.dispatch('safe_divide')(numerator, denominator)) }}
{%- endmacro %}

{% macro default__safe_divide(numerator, denominator) -%}
    (cast({{ numerator }} as double) / nullif({{ denominator }}, 0))
{%- endmacro %}

{% macro bigquery__safe_divide(numerator, denominator) -%}
    safe_divide({{ numerator }}, {{ denominator }})
{%- endmacro %}


{#
  Primeiro dia do período (week, month, quarter) de uma data, como DATE.
  Semana sempre de segunda a domingo nos dois bancos.
  DuckDB  : date_trunc('week', d) já começa na segunda (ISO).
  BigQuery: date_trunc(d, week) começaria no DOMINGO; por isso week(monday).
#}
{% macro period_start(datepart, column) -%}
    {{ return(adapter.dispatch('period_start')(datepart, column)) }}
{%- endmacro %}

{% macro default__period_start(datepart, column) -%}
    cast(date_trunc('{{ datepart }}', {{ column }}) as date)
{%- endmacro %}

{% macro bigquery__period_start(datepart, column) -%}
    {%- if datepart == 'week' -%}
        date_trunc({{ column }}, week(monday))
    {%- else -%}
        date_trunc({{ column }}, {{ datepart }})
    {%- endif -%}
{%- endmacro %}


{#
  Uma linha por dia entre start_date e end_date (inclusive), coluna date_day.
  (dbt.date_spine faria uma consulta ao banco já na compilação; esta versão é SQL puro.)
#}
{% macro day_spine(start_date, end_date) -%}
    {{ return(adapter.dispatch('day_spine')(start_date, end_date)) }}
{%- endmacro %}

{% macro default__day_spine(start_date, end_date) -%}
    select cast(day_value as date) as date_day
    from generate_series(date '{{ start_date }}', date '{{ end_date }}', interval 1 day) as series(day_value)
{%- endmacro %}

{% macro bigquery__day_spine(start_date, end_date) -%}
    select date_day
    from unnest(generate_date_array(date '{{ start_date }}', date '{{ end_date }}')) as date_day
{%- endmacro %}
