-- Singular test (warn only): a USD stablecoin priced outside [0.5, 1.5] is either a
-- data error or a severe depeg event; either way someone must look at it.
{{ config(severity='warn') }}

select f.coin_run_key, f.coin_id, f.price_usd
from {{ ref('fct_coin_market_hourly') }} as f
join {{ ref('dim_coin') }} as d using (coin_id)
where d.is_usd_stablecoin
  and (f.price_usd < 0.5 or f.price_usd > 1.5)
