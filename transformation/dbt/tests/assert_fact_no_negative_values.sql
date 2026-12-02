-- Singular test: prices, market caps and volumes can never be negative in the fact table.
select coin_run_key, price_usd, market_cap_usd, volume_24h_usd
from {{ ref('fct_coin_market_hourly') }}
where price_usd < 0
   or market_cap_usd < 0
   or volume_24h_usd < 0
