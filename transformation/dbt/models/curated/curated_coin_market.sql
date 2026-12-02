-- One typed row per coin per hourly run, with range guards.
with src as (
    select run_id, ingested_at, payload
    from {{ source('coingecko', 'landing') }}
    where entity = 'markets'
),

parsed as (
    select
        run_id,
        ingested_at,
        json_value(payload, '$.id')                                                    as coin_id,
        lower(json_value(payload, '$.symbol'))                                         as symbol,
        json_value(payload, '$.name')                                                  as coin_name,
        safe_cast(json_value(payload, '$.current_price') as float64)                   as price_usd,
        safe_cast(json_value(payload, '$.market_cap') as float64)                      as market_cap_usd,
        safe_cast(json_value(payload, '$.market_cap_rank') as int64)                   as market_cap_rank,
        safe_cast(json_value(payload, '$.total_volume') as float64)                    as volume_24h_usd,
        safe_cast(json_value(payload, '$.high_24h') as float64)                        as high_24h_usd,
        safe_cast(json_value(payload, '$.low_24h') as float64)                         as low_24h_usd,
        safe_cast(json_value(payload, '$.price_change_percentage_1h_in_currency') as float64)  as price_change_pct_1h,
        safe_cast(json_value(payload, '$.price_change_percentage_24h_in_currency') as float64) as price_change_pct_24h,
        safe_cast(json_value(payload, '$.price_change_percentage_7d_in_currency') as float64)  as price_change_pct_7d,
        safe_cast(json_value(payload, '$.circulating_supply') as float64)              as circulating_supply,
        safe_cast(json_value(payload, '$.last_updated') as timestamp)                  as source_updated_at
    from src
),

guarded as (
    select *
    from parsed
    where coin_id is not null
      and price_usd is not null
      and price_usd >= 0
      and (market_cap_usd is null or market_cap_usd >= 0)
      and (volume_24h_usd is null or volume_24h_usd >= 0)
      and (market_cap_rank is null or market_cap_rank > 0)
)

select *
from guarded
qualify row_number() over (partition by run_id, coin_id order by ingested_at desc) = 1
