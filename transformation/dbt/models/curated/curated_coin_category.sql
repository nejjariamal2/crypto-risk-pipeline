-- Membership of coins in the tracked categories, per run (bridge coin <-> sector).
select distinct
    run_id,
    json_value(payload, '$.id') as coin_id,
    category_id,
    category_priority
from {{ source('coingecko', 'landing') }}
where entity = 'category_members'
  and json_value(payload, '$.id') is not null
  and category_id is not null
