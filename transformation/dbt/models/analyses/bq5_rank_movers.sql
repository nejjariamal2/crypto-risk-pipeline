/*
  BUSINESS QUESTION 5 - Rank movers (uses the SCD2 snapshot)
  Which coins moved the most in the market-cap ranking since we started
  tracking them, and which entered or left the top K?
*/
with snap as (
    select coin_id, symbol, market_cap_rank, dbt_valid_from, dbt_valid_to
    from {{ ref('snap_coin_rank') }}
),

per_coin as (
    select
        coin_id,
        array_agg(symbol ignore nulls order by dbt_valid_from desc limit 1)[safe_offset(0)]   as symbol,
        count(*) - 1                                                                            as n_rank_changes,
        array_agg(market_cap_rank ignore nulls order by dbt_valid_from limit 1)[safe_offset(0)]      as first_rank,
        array_agg(market_cap_rank ignore nulls order by dbt_valid_from desc limit 1)[safe_offset(0)] as latest_rank,
        logical_or(dbt_valid_to is null)                                                        as is_currently_tracked
    from snap
    group by coin_id
)

select
    coin_id,
    symbol,
    n_rank_changes,
    first_rank,
    latest_rank,
    first_rank - latest_rank as rank_gain,
    is_currently_tracked,
    case
        when first_rank > {{ var('top_rank_threshold') }}
             and latest_rank <= {{ var('top_rank_threshold') }}
             and is_currently_tracked                              then 'entered_top'
        when first_rank <= {{ var('top_rank_threshold') }}
             and (latest_rank > {{ var('top_rank_threshold') }}
                  or not is_currently_tracked)                     then 'left_top'
        else 'no_change'
    end                      as top_k_movement
from per_coin
order by abs(first_rank - latest_rank) desc
