/*
  BUSINESS QUESTION 2 - Volatility ranking
  Which coins have been the most volatile over the last N hours
  (standard deviation of consecutive hourly returns)?
  Only consecutive hourly observations are used, so a gap in collection
  does not inflate a coin's volatility.
*/
with window_end as (
    select max(run_id) as max_run from {{ ref('fct_coin_market_hourly') }}
)

select
    f.coin_id,
    d.symbol,
    d.primary_category_id,
    count(f.return_since_prev_obs)                             as n_hourly_returns,
    round(stddev_samp(f.return_since_prev_obs) * 100, 3)       as hourly_volatility_pct,
    round(min(f.return_since_prev_obs) * 100, 3)               as worst_hour_pct,
    round(max(f.return_since_prev_obs) * 100, 3)               as best_hour_pct,
    rank() over (order by stddev_samp(f.return_since_prev_obs) desc) as volatility_rank
from {{ ref('fct_coin_market_hourly') }} as f
cross join window_end as w
join {{ ref('dim_coin') }} as d on d.coin_id = f.coin_id
where f.run_id > timestamp_sub(w.max_run, interval {{ var('volatility_window_hours') }} hour)
  and f.hours_since_prev_obs = 1
group by f.coin_id, d.symbol, d.primary_category_id
having count(f.return_since_prev_obs) >= {{ var('min_observations') }}
