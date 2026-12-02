-- Coin dimension (type 1, current attributes). Full history lives in snap_coin_rank (SCD2).
with latest as (
    select *
    from {{ ref('curated_coin_market') }}
    qualify row_number() over (partition by coin_id order by run_id desc) = 1
),

seen as (
    select coin_id, min(run_id) as first_seen_at, max(run_id) as last_seen_at
    from {{ ref('curated_coin_market') }}
    group by coin_id
),

-- Primary sector = highest-priority tracked category in the latest membership run
primary_category as (
    select coin_id, category_id
    from {{ ref('curated_coin_category') }}
    where run_id = (select max(run_id) from {{ ref('curated_coin_category') }})
    qualify row_number() over (partition by coin_id order by category_priority) = 1
)

select
    l.coin_id,
    l.symbol,
    l.coin_name,
    coalesce(pc.category_id, 'other')                                             as primary_category_id,
    l.coin_id in ('{{ var("usd_stablecoin_ids") | join("', '") }}')               as is_usd_stablecoin,
    l.market_cap_rank                                                             as current_market_cap_rank,
    s.first_seen_at,
    s.last_seen_at
from latest as l
join seen as s using (coin_id)
left join primary_category as pc using (coin_id)
