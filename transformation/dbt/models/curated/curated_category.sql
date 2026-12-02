-- Latest known attributes of every CoinGecko category.
with parsed as (
    select
        run_id,
        ingested_at,
        json_value(payload, '$.id')                                            as category_id,
        json_value(payload, '$.name')                                          as category_name,
        safe_cast(json_value(payload, '$.market_cap') as float64)              as market_cap_usd,
        safe_cast(json_value(payload, '$.market_cap_change_24h') as float64)   as market_cap_change_pct_24h,
        safe_cast(json_value(payload, '$.volume_24h') as float64)              as volume_24h_usd
    from {{ source('coingecko', 'landing') }}
    where entity = 'categories'
)

select * except (ingested_at)
from parsed
where category_id is not null
qualify row_number() over (partition by category_id order by run_id desc, ingested_at desc) = 1
