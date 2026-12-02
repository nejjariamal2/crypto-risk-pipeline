# PART 2 - TRANSFORM: dbt datasets, Cloud Composer (optional, billed while idle),
# DAG + dbt project upload into the Composer bucket.

locals {
  dbt_cfg = local.cfg.dbt
  dbt_dir = "${path.module}/../transformation/dbt"
  dbt_files = toset([
    for f in fileset(local.dbt_dir, "**") : f
    if !startswith(f, "target/") && !startswith(f, "logs/") && !startswith(f, "dbt_packages/") && f != ".user.yml"
  ])
  dbt_datasets = toset([
    local.dbt_cfg.curated_dataset,
    local.dbt_cfg.snapshot_dataset,
    local.dbt_cfg.marts_dataset,
  ])
}

resource "google_bigquery_dataset" "dbt" {
  for_each                   = local.dbt_datasets
  dataset_id                 = each.value
  location                   = var.bq_location
  delete_contents_on_destroy = true
  depends_on                 = [google_project_service.apis]
}

# ---------- Composer service account + IAM ----------
data "google_project" "this" {}

resource "google_service_account" "composer" {
  count        = var.enable_composer ? 1 : 0
  account_id   = "${local.names.composer_env}-sa"
  display_name = "Composer worker (runs collect trigger + dbt)"
}

resource "google_project_iam_member" "composer_agent" {
  count   = var.enable_composer ? 1 : 0
  project = var.project_id
  role    = "roles/composer.ServiceAgentV2Ext"
  member  = "serviceAccount:service-${data.google_project.this.number}@cloudcomposer-accounts.iam.gserviceaccount.com"

  depends_on = [google_project_service.apis]
}

resource "google_project_iam_member" "composer_roles" {
  for_each = var.enable_composer ? toset(["roles/composer.worker", "roles/bigquery.jobUser"]) : toset([])
  project  = var.project_id
  role     = each.value
  member   = "serviceAccount:${google_service_account.composer[0].email}"
}

resource "google_bigquery_dataset_iam_member" "composer_dbt" {
  for_each   = var.enable_composer ? local.dbt_datasets : toset([])
  dataset_id = google_bigquery_dataset.dbt[each.value].dataset_id
  role       = "roles/bigquery.dataEditor"
  member     = "serviceAccount:${google_service_account.composer[0].email}"
}

resource "google_bigquery_dataset_iam_member" "composer_landing" {
  count      = var.enable_composer ? 1 : 0
  dataset_id = google_bigquery_dataset.landing.dataset_id
  role       = "roles/bigquery.dataViewer"
  member     = "serviceAccount:${google_service_account.composer[0].email}"
}

resource "google_cloud_run_service_iam_member" "composer_invoker" {
  count    = var.enable_composer ? 1 : 0
  location = var.region
  service  = google_cloudfunctions2_function.collect.name
  role     = "roles/run.invoker"
  member   = "serviceAccount:${google_service_account.composer[0].email}"
}

# ---------- Composer environment ----------
resource "google_composer_environment" "this" {
  count  = var.enable_composer ? 1 : 0
  name   = local.names.composer_env
  region = var.region

  config {
    environment_size = "ENVIRONMENT_SIZE_SMALL"

    software_config {
      image_version = var.composer_image_version
      pypi_packages = {
        "dbt-bigquery" = "~=1.9"
      }
      env_variables = {
        COLLECT_URL          = google_cloudfunctions2_function.collect.service_config[0].uri
        PIPELINE_PROJECT     = var.project_id
        BQ_LOCATION          = var.bq_location
        DBT_LANDING_DATASET  = local.names.landing_dataset
        DBT_LANDING_TABLE    = local.names.landing_table
        DBT_CURATED_DATASET  = local.dbt_cfg.curated_dataset
        DBT_SNAPSHOT_DATASET = local.dbt_cfg.snapshot_dataset
        DBT_MARTS_DATASET    = local.dbt_cfg.marts_dataset
      }
    }

    node_config {
      service_account = google_service_account.composer[0].email
    }
  }

  depends_on = [
    google_project_iam_member.composer_agent,
    google_project_iam_member.composer_roles,
  ]
}

locals {
  # dag_gcs_prefix looks like gs://<bucket>/dags
  composer_bucket = var.enable_composer ? trimsuffix(trimprefix(google_composer_environment.this[0].config[0].dag_gcs_prefix, "gs://"), "/dags") : ""
}

resource "google_storage_bucket_object" "dag" {
  count  = var.enable_composer ? 1 : 0
  bucket = local.composer_bucket
  name   = "dags/crypto_risk_pipeline_dag.py"
  source = "${path.module}/../transformation/dags/crypto_risk_pipeline_dag.py"
}

# The Composer bucket's data/ folder is mounted at /home/airflow/gcs/data
resource "google_storage_bucket_object" "dbt" {
  for_each = var.enable_composer ? local.dbt_files : toset([])
  bucket   = local.composer_bucket
  name     = "data/dbt/${each.value}"
  source   = "${local.dbt_dir}/${each.value}"
}
