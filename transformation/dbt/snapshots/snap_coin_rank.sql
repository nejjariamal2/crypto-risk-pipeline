{#
  SCD Type 2 on coins: a new version every time a coin's market-cap rank,
  symbol or name changes. A coin that leaves the top-N gets its version closed.
#}
{% snapshot snap_coin_rank %}

{{
    config(
        target_schema=env_var('DBT_SNAPSHOT_DATASET'),
        unique_key='coin_id',
        strategy='check',
        check_cols=['market_cap_rank', 'symbol', 'coin_name'],
        invalidate_hard_deletes=True,
    )
}}

select coin_id, symbol, coin_name, market_cap_rank, observed_at
from {{ ref('curated_coin_latest') }}

{% endsnapshot %}
