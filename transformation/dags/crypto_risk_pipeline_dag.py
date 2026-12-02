"""Crypto market risk pipeline: collect (Cloud Run function) -> freshness check -> dbt build.

All settings come from Composer environment variables set by Terraform
(terraform/transformation.tf), never hardcoded here.
"""
import os
from datetime import datetime, timedelta

import google.auth.transport.requests
import google.oauth2.id_token
import requests
from airflow import DAG
from airflow.operators.bash import BashOperator
from airflow.operators.python import PythonOperator

COLLECT_URL = os.environ.get("COLLECT_URL", "")
DBT_DIR = "/home/airflow/gcs/data/dbt"  # Composer bucket data/ folder, uploaded by Terraform
DBT_ENV = {
    # gcsfuse mount is slow for writes: keep dbt artefacts on local disk
    "DBT_TARGET_PATH": "/tmp/dbt_target",
    "DBT_LOG_PATH": "/tmp/dbt_logs",
}
DBT = f"dbt {{cmd}} --project-dir {DBT_DIR} --profiles-dir {DBT_DIR}"


def trigger_collect():
    """Call the private collect function with an OIDC token of the Composer service account."""
    if not COLLECT_URL:
        raise RuntimeError("COLLECT_URL env var is not set on the Composer environment")
    auth_request = google.auth.transport.requests.Request()
    token = google.oauth2.id_token.fetch_id_token(auth_request, COLLECT_URL)
    resp = requests.post(
        COLLECT_URL, headers={"Authorization": f"Bearer {token}"}, json={}, timeout=600
    )
    print(resp.text)
    resp.raise_for_status()
    return resp.json()


default_args = {
    "owner": "data-eng",
    "retries": 1,
    "retry_delay": timedelta(minutes=5),
}

with DAG(
    dag_id="crypto_risk_pipeline",
    description="CoinGecko -> GCS -> BigQuery landing -> dbt (curated, SCD2, star schema, business views)",
    schedule="15 * * * *",
    start_date=datetime(2026, 12, 1),
    catchup=False,
    max_active_runs=1,
    default_args=default_args,
    tags=["capstone", "crypto", "dbt"],
) as dag:
    collect = PythonOperator(task_id="collect", python_callable=trigger_collect)

    source_freshness = BashOperator(
        task_id="dbt_source_freshness",
        bash_command=DBT.format(cmd="source freshness"),
        env=DBT_ENV,
        append_env=True,
    )

    # dbt build = run + snapshot + test, in dependency order
    dbt_build = BashOperator(
        task_id="dbt_build",
        bash_command=DBT.format(cmd="build"),
        env=DBT_ENV,
        append_env=True,
    )

    collect >> source_freshness >> dbt_build
