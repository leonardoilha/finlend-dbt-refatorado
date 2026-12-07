-- Grão: um dia. Calendário exigido pelo MetricFlow.
with
    days as (
        select cast(day_value as date) as date_day
        from generate_series(date '2025-01-01', date '2027-12-31', interval 1 day) as series(day_value)
    )

select *
from days
