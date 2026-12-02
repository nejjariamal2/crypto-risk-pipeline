-- Singular test: every landed run must contain market rows (detects a partial/broken ingestion).
select run_id
from {{ source('coingecko', 'landing') }}
group by run_id
having countif(entity = 'markets') = 0
