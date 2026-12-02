-- Sector dimension: the tracked categories (from config, via the landed data) + 'other'.
with tracked as (
    select category_id, min(category_priority) as priority
    from {{ ref('curated_coin_category') }}
    group by category_id
)

select
    t.category_id,
    coalesce(c.category_name, t.category_id) as category_name,
    t.priority,
    c.market_cap_usd                         as latest_category_market_cap_usd
from tracked as t
left join {{ ref('curated_category') }} as c using (category_id)

union all

select 'other', 'Other / untracked', 999, cast(null as float64)
