-- Grão: um dia. Calendário exigido pelo MetricFlow.
with
    days as (
        {{ day_spine('2025-01-01', '2027-12-31') }}
    )

select *
from days
