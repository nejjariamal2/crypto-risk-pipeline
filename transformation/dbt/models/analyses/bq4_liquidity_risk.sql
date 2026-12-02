/*
  BUSINESS QUESTION 4 - Liquidity risk
  In the latest run, which coins would be hardest to exit in a stress scenario,
  i.e. have a low 24h traded volume relative to their market cap?
*/
select
    f.coin_id,
    d.symbol,
    d.primary_category_id,
    f.market_cap_rank,
    f.market_cap_usd,
    f.volume_24h_usd,
    round(f.liquidity_ratio, 4) as liquidity_ratio,
    case
        when f.liquidity_ratio < {{ var('liquidity_low') }}  then 'low'
        when f.liquidity_ratio < {{ var('liquidity_high') }} then 'medium'
        else 'high'
    end                         as liquidity_tier
from {{ ref('fct_coin_market_hourly') }} as f
join {{ ref('dim_coin') }} as d using (coin_id)
where f.run_id = (select max(run_id) from {{ ref('fct_coin_market_hourly') }})
  and f.liquidity_ratio is not null
order by f.liquidity_ratio
