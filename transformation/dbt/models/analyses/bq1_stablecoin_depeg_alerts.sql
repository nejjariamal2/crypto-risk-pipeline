/*
  BUSINESS QUESTION 1 - Stablecoin depeg alert
  Is any USD stablecoin drifting away from its $1 peg right now, and how far
  has each one drifted at worst over the observed period?
  Status: ok | alert (> depeg_threshold) | critical (> 4x depeg_threshold).
*/
with obs as (
    select f.run_id, f.coin_id, d.symbol, f.price_usd, abs(f.price_usd - 1) as abs_deviation
    from {{ ref('fct_coin_market_hourly') }} as f
    join {{ ref('dim_coin') }} as d using (coin_id)
    where d.is_usd_stablecoin
),

latest as (
    select *
    from obs
    qualify row_number() over (partition by coin_id order by run_id desc) = 1
),

history as (
    select
        coin_id,
        max(abs_deviation)                                             as max_abs_deviation,
        countif(abs_deviation > {{ var('depeg_threshold') }})          as n_alert_hours,
        count(*)                                                       as n_observations
    from obs
    group by coin_id
)

select
    l.coin_id,
    l.symbol,
    l.run_id                                 as last_observed_at,
    l.price_usd                              as last_price_usd,
    round(l.abs_deviation * 100, 3)          as current_deviation_pct,
    round(h.max_abs_deviation * 100, 3)      as max_deviation_pct,
    h.n_alert_hours,
    h.n_observations,
    case
        when l.abs_deviation > 4 * {{ var('depeg_threshold') }} then 'critical'
        when l.abs_deviation > {{ var('depeg_threshold') }}     then 'alert'
        else 'ok'
    end                                      as depeg_status
from latest as l
join history as h using (coin_id)
order by current_deviation_pct desc
