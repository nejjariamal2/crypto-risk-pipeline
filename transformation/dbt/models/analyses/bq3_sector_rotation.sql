/*
  BUSINESS QUESTION 3 - Sector rotation
  Which sectors are gaining or losing market-cap share (among the top-N coins)
  between the first and the latest collected run?
*/
with by_run as (
    select run_id, category_id, sum(market_cap_usd) as category_market_cap
    from {{ ref('fct_coin_market_hourly') }}
    group by run_id, category_id
),

shares as (
    select
        run_id,
        category_id,
        category_market_cap,
        safe_divide(category_market_cap, sum(category_market_cap) over (partition by run_id)) as share
    from by_run
),

bounds as (
    select min(run_id) as first_run, max(run_id) as last_run
    from {{ ref('fct_coin_market_hourly') }}
),

pivoted as (
    select
        s.category_id,
        max(if(s.run_id = b.first_run, s.share, null))               as share_first,
        max(if(s.run_id = b.last_run,  s.share, null))               as share_last,
        max(if(s.run_id = b.first_run, s.category_market_cap, null)) as mcap_first,
        max(if(s.run_id = b.last_run,  s.category_market_cap, null)) as mcap_last
    from shares as s
    cross join bounds as b
    group by s.category_id
)

select
    p.category_id,
    dc.category_name,
    round(p.share_first * 100, 3)                              as share_first_run_pct,
    round(p.share_last * 100, 3)                               as share_last_run_pct,
    round((p.share_last - p.share_first) * 100, 3)             as share_change_pp,
    round((safe_divide(p.mcap_last, p.mcap_first) - 1) * 100, 3) as market_cap_change_pct
from pivoted as p
join {{ ref('dim_category') }} as dc using (category_id)
order by share_change_pp desc
