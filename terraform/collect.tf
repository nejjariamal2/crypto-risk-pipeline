# PART 1 - COLLECT: APIs, landing bucket, landing dataset/table, secret,
# collect function + its service account, hourly scheduler heartbeat.

locals {
  cfg         = yamldecode(file("${path.module}/../collect/config/pipeline.yaml"))
  names       = local.cfg.names
  bucket_name = "${var.project_id}-${local.names.bucket_suffix}"
}

resource "google_project_service" "apis" {
  for_each = toset([
    "artifactregistry.googleapis.com",
    "bigquery.googleapis.com",
    "cloudbuild.googleapis.com",
    "cloudfunctions.googleapis.com",
    "cloudresourcemanager.googleapis.com",
    "cloudscheduler.googleapis.com",
    "composer.googleapis.com",
    "iam.googleapis.com",
    "run.googleapis.com",
    "secretmanager.googleapis.com",
    "storage.googleapis.com",
  ])
  service            = each.value
  disable_on_destroy = false
}

# ---------- Storage ----------
resource "google_storage_bucket" "landing" {
  name                        = local.bucket_name
  location                    = var.region
  uniform_bucket_level_access = true
  force_destroy               = true
  depends_on                  = [google_project_service.apis]
}

resource "google_storage_bucket" "function_source" {
  name                        = "${local.bucket_name}-src"
  location                    = var.region
  uniform_bucket_level_access = true
  force_destroy               = true
  depends_on                  = [google_project_service.apis]
}

# ---------- BigQuery landing ----------
resource "google_bigquery_dataset" "landing" {
  dataset_id                 = local.names.landing_dataset
  location                   = var.bq_location
  delete_contents_on_destroy = true
  depends_on                 = [google_project_service.apis]
}

resource "google_bigquery_table" "landing" {
  dataset_id          = google_bigquery_dataset.landing.dataset_id
  table_id            = local.names.landing_table
  deletion_protection = false
  schema              = file("${path.module}/../collect/config/landing_schema.json")

  time_partitioning {
    type  = "HOUR"
    field = "run_id"
  }
  clustering = ["entity"]
}

# ---------- Secret (value added by hand after the first apply) ----------
resource "google_secret_manager_secret" "api_key" {
  secret_id = local.names.secret_id
  replication {
    auto {}
  }
  depends_on = [google_project_service.apis]
}

# ---------- Service account for the collect function ----------
resource "google_service_account" "collect" {
  account_id   = local.names.function_sa
  display_name = "Crypto collect function"
}

resource "google_storage_bucket_iam_member" "collect_bucket" {
  bucket = google_storage_bucket.landing.name
  role   = "roles/storage.objectAdmin"
  member = "serviceAccount:${google_service_account.collect.email}"
}

resource "google_bigquery_dataset_iam_member" "collect_landing" {
  dataset_id = google_bigquery_dataset.landing.dataset_id
  role       = "roles/bigquery.dataEditor"
  member     = "serviceAccount:${google_service_account.collect.email}"
}

resource "google_project_iam_member" "collect_job_user" {
  project = var.project_id
  role    = "roles/bigquery.jobUser"
  member  = "serviceAccount:${google_service_account.collect.email}"
}

resource "google_secret_manager_secret_iam_member" "collect_secret" {
  secret_id = google_secret_manager_secret.api_key.id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.collect.email}"
}

# ---------- Collect function (Cloud Run functions, gen2) ----------
data "archive_file" "collect_src" {
  type        = "zip"
  source_dir  = "${path.module}/../collect"
  output_path = "${path.module}/.build/collect.zip"
  excludes    = [".env", ".env.example"]
}

resource "google_storage_bucket_object" "collect_src" {
  name   = "collect-${data.archive_file.collect_src.output_md5}.zip"
  bucket = google_storage_bucket.function_source.name
  source = data.archive_file.collect_src.output_path
}

resource "google_cloudfunctions2_function" "collect" {
  name     = local.names.function_name
  location = var.region

  build_config {
    runtime     = "python312"
    entry_point     = "collect"
    service_account = google_service_account.build.id
    source {
      storage_source {
        bucket = google_storage_bucket.function_source.name
        object = google_storage_bucket_object.collect_src.name
      }
    }
  }

  service_config {
    available_memory               = "512M"
    timeout_seconds                = 300
    max_instance_count             = 1
    ingress_settings               = "ALLOW_ALL"
    all_traffic_on_latest_revision = true
    service_account_email          = google_service_account.collect.email

    environment_variables = {
      PIPELINE_PROJECT = var.project_id
      BQ_LOCATION      = var.bq_location
    }

    secret_environment_variables {
      key        = "COINGECKO_API_KEY"
      project_id = var.project_id
      secret     = google_secret_manager_secret.api_key.secret_id
      version    = "latest"
    }
  }

  depends_on = [
    google_project_service.apis,
    google_secret_manager_secret_iam_member.collect_secret,
    google_project_iam_member.build_roles,
  ]
}

# ---------- Hourly heartbeat (Cloud Scheduler -> function, OIDC auth) ----------
resource "google_service_account" "scheduler" {
  account_id   = "${local.names.function_sa}-sched"
  display_name = "Scheduler invoker for the collect function"
}

resource "google_cloud_run_service_iam_member" "scheduler_invoker" {
  location = var.region
  service  = google_cloudfunctions2_function.collect.name
  role     = "roles/run.invoker"
  member   = "serviceAccount:${google_service_account.scheduler.email}"
}

resource "google_cloud_scheduler_job" "collect" {
  count            = var.enable_scheduler ? 1 : 0
  name             = local.names.scheduler_job
  region           = var.region
  schedule         = local.cfg.collect.schedule
  time_zone        = "Etc/UTC"
  attempt_deadline = "320s"

  http_target {
    http_method = "POST"
    uri         = google_cloudfunctions2_function.collect.service_config[0].uri
    oidc_token {
      service_account_email = google_service_account.scheduler.email
      audience              = google_cloudfunctions2_function.collect.service_config[0].uri
    }
  }

  depends_on = [google_cloud_run_service_iam_member.scheduler_invoker]
}
