"""PART 1 - COLLECT.

CoinGecko API -> one NDJSON file per hourly run in Cloud Storage
             -> BigQuery landing table (hourly partition, WRITE_TRUNCATE).

Idempotency: run_id is the UTC hour. Re-running within the same hour
overwrites the same GCS object and the same BigQuery partition, so the
scheduler and the Airflow DAG can both trigger it without creating duplicates.
"""
import json
import logging
import os
import time
from datetime import datetime, timezone
from pathlib import Path

import functions_framework
import requests
import yaml
from google.cloud import bigquery, storage

HERE = Path(__file__).resolve().parent
CONFIG = yaml.safe_load((HERE / "config" / "pipeline.yaml").read_text())
SCHEMA_PATH = HERE / "config" / "landing_schema.json"

logging.basicConfig(level=logging.INFO)
log = logging.getLogger("collect")


def _env(name: str) -> str:
    value = os.environ.get(name)
    if not value:
        raise RuntimeError(f"Missing environment variable {name}")
    return value


class CoinGecko:
    """Tiny client for the CoinGecko Demo API with polite retry/backoff."""

    def __init__(self, base_url: str, api_key: str, sleep_s: float):
        self.base_url = base_url.rstrip("/")
        self.sleep_s = sleep_s
        self.session = requests.Session()
        self.session.headers.update(
            {"x-cg-demo-api-key": api_key, "accept": "application/json"}
        )
        self.calls = 0

    def get(self, path: str, params: dict | None = None):
        resp = None
        for attempt in range(5):
            resp = self.session.get(f"{self.base_url}{path}", params=params, timeout=30)
            self.calls += 1
            if resp.status_code == 429 or resp.status_code >= 500:
                wait = int(resp.headers.get("retry-after", 0) or 0) or 5 * 2**attempt
                log.warning("HTTP %s on %s, retrying in %ss", resp.status_code, path, wait)
                time.sleep(wait)
                continue
            resp.raise_for_status()
            time.sleep(self.sleep_s)
            return resp.json()
        resp.raise_for_status()
        raise RuntimeError(f"Gave up on {path} after retries")


def run_collect() -> dict:
    cfg, names = CONFIG["collect"], CONFIG["names"]
    project = _env("PIPELINE_PROJECT")
    location = _env("BQ_LOCATION")
    bucket_name = f"{project}-{names['bucket_suffix']}"

    now = datetime.now(timezone.utc)
    run_id = now.replace(minute=0, second=0, microsecond=0)
    cg = CoinGecko(cfg["base_url"], _env("COINGECKO_API_KEY"), cfg["sleep_between_calls_s"])

    rows: list[dict] = []

    def add(entity: str, obj: dict, category_id=None, priority=None):
        rows.append(
            {
                "run_id": run_id.isoformat(),
                "ingested_at": now.isoformat(),
                "entity": entity,
                "category_id": category_id,
                "category_priority": priority,
                "payload": json.dumps(obj, separators=(",", ":")),
            }
        )

    # 1. Market snapshot of the top N coins (fact grain: coin x run)
    markets = cg.get(
        "/coins/markets",
        {
            "vs_currency": cfg["vs_currency"],
            "order": "market_cap_desc",
            "per_page": cfg["top_n"],
            "page": 1,
            "price_change_percentage": "1h,24h,7d",
        },
    )
    if not markets:
        raise RuntimeError("Empty /coins/markets response, aborting run")
    for coin in markets:
        add("markets", coin)

    # 2. Category reference data (names, sector market cap)
    for cat in cg.get("/coins/categories"):
        add("categories", cat)

    # 3. Membership of coins in the tracked categories (coin -> sector)
    for priority, category in enumerate(cfg["tracked_categories"], start=1):
        members = cg.get(
            "/coins/markets",
            {
                "vs_currency": cfg["vs_currency"],
                "category": category,
                "order": "market_cap_desc",
                "per_page": cfg["category_page_size"],
                "page": 1,
            },
        )
        for coin in members:
            add("category_members", {"id": coin["id"], "symbol": coin.get("symbol")},
                category, priority)

    # Landing file: one per run (= raw history), overwritten if the hour is re-run
    blob_path = f"{cfg['raw_prefix']}/dt={run_id:%Y-%m-%d}/run_{run_id:%Y%m%dT%H}00Z.ndjson"
    body = "\n".join(json.dumps(r) for r in rows)
    storage.Client(project=project).bucket(bucket_name).blob(blob_path).upload_from_string(
        body, content_type="application/x-ndjson"
    )
    gcs_uri = f"gs://{bucket_name}/{blob_path}"

    # Load into this hour's partition only, replacing it (idempotent)
    bq = bigquery.Client(project=project)
    destination = (
        f"{project}.{names['landing_dataset']}.{names['landing_table']}${run_id:%Y%m%d%H}"
    )
    job = bq.load_table_from_uri(
        gcs_uri,
        destination,
        job_config=bigquery.LoadJobConfig(
            source_format=bigquery.SourceFormat.NEWLINE_DELIMITED_JSON,
            write_disposition=bigquery.WriteDisposition.WRITE_TRUNCATE,
            schema=bq.schema_from_json(str(SCHEMA_PATH)),
        ),
        location=location,
    )
    job.result()

    result = {
        "status": "ok",
        "run_id": run_id.isoformat(),
        "gcs_uri": gcs_uri,
        "rows_loaded": job.output_rows,
        "coins": len(markets),
        "api_calls": cg.calls,
    }
    log.info(result)
    return result


@functions_framework.http
def collect(request):
    """HTTP entry point (Cloud Run function), called by Cloud Scheduler and Airflow."""
    try:
        return json.dumps(run_collect()), 200, {"Content-Type": "application/json"}
    except Exception as exc:  # surface the error to the caller (DAG task fails)
        log.exception("Collect failed")
        return json.dumps({"status": "error", "error": str(exc)}), 500, {
            "Content-Type": "application/json"
        }


if __name__ == "__main__":
    # Local run: reads collect/.env (see .env.example)
    try:
        from dotenv import load_dotenv

        load_dotenv(HERE / ".env")
    except ImportError:
        pass
    print(json.dumps(run_collect(), indent=2))
