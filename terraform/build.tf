# Dedicated Cloud Build service account for building the collect function.
# Recent projects no longer give the default compute service account the
# permissions Cloud Build needs, so the build would fail without this.
resource "google_service_account" "build" {
  account_id   = "${local.names.function_name}-build"
  display_name = "Cloud Build for the collect function"
}

resource "google_project_iam_member" "build_roles" {
  for_each = toset([
    "roles/cloudbuild.builds.builder",
    "roles/logging.logWriter",
    "roles/artifactregistry.writer",
    "roles/storage.objectViewer",
  ])
  project = var.project_id
  role    = each.value
  member  = "serviceAccount:${google_service_account.build.email}"
}
