-- Calendar dimension covering every collected day.
with bounds as (
    select date(min(run_id)) as first_day, date(max(run_id)) as last_day
    from {{ ref('curated_coin_market') }}
)

select
    d                                   as date_key,
    extract(year from d)                as year,
    extract(month from d)               as month,
    extract(day from d)                 as day_of_month,
    format_date('%A', d)                as day_name,
    extract(dayofweek from d) in (1, 7) as is_weekend
from bounds, unnest(generate_date_array(first_day, last_day)) as d
