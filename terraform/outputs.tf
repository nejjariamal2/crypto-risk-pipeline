output "landing_bucket" {
  value = google_storage_bucket.landing.name
}

output "landing_table" {
  value = "${var.project_id}.${google_bigquery_dataset.landing.dataset_id}.${google_bigquery_table.landing.table_id}"
}

output "collect_url" {
  value = google_cloudfunctions2_function.collect.service_config[0].uri
}

output "secret_id" {
  value = google_secret_manager_secret.api_key.secret_id
}

output "airflow_uri" {
  value = var.enable_composer ? google_composer_environment.this[0].config[0].airflow_uri : "Composer disabled (enable_composer = false)"
}
