-- Fact table. Grain: one row per coin per hourly run.
with m as (
    select * from {{ ref('curated_coin_market') }}
)

select
    concat(m.coin_id, '|', format_timestamp('%Y%m%d%H', m.run_id))     as coin_run_key,
    m.run_id,
    m.coin_id,
    c.primary_category_id                                              as category_id,
    date(m.run_id)                                                     as date_key,
    extract(hour from m.run_id)                                        as hour_key,
    m.price_usd,
    m.market_cap_usd,
    m.market_cap_rank,
    m.volume_24h_usd,
    m.price_change_pct_1h,
    m.price_change_pct_24h,
    m.price_change_pct_7d,
    safe_divide(m.volume_24h_usd, m.market_cap_usd)                    as liquidity_ratio,
    safe_divide(m.price_usd, lag(m.price_usd) over w) - 1              as return_since_prev_obs,
    timestamp_diff(m.run_id, lag(m.run_id) over w, hour)               as hours_since_prev_obs
from m
left join {{ ref('dim_coin') }} as c using (coin_id)
window w as (partition by m.coin_id order by m.run_id)
