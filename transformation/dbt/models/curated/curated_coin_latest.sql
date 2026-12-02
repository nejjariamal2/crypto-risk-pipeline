-- Current state of each coin in the latest run: the input of the SCD2 snapshot.
with latest_run as (
    select max(run_id) as run_id from {{ ref('curated_coin_market') }}
)

select
    m.coin_id,
    m.symbol,
    m.coin_name,
    m.market_cap_rank,
    m.run_id as observed_at
from {{ ref('curated_coin_market') }} as m
join latest_run using (run_id)
