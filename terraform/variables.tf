variable "project_id" {
  description = "GCP project ID"
  type        = string
}

variable "region" {
  description = "Region for the bucket, the function, Cloud Scheduler and Composer"
  type        = string
  default     = "europe-west1"
}

variable "bq_location" {
  description = "BigQuery location for every dataset"
  type        = string
  default     = "EU"
}

variable "enable_scheduler" {
  description = "Hourly Cloud Scheduler heartbeat that calls the collect function (cheap; keeps history growing even without Composer)"
  type        = bool
  default     = true
}

variable "enable_composer" {
  description = "Create Cloud Composer (billed while idle, takes ~25 min). Turn on for the demo, then destroy."
  type        = bool
  default     = false
}

variable "composer_image_version" {
  description = "Composer image version. Reuse the exact value from the in-class project if unsure."
  type        = string
  default     = "composer-3-airflow-2"
}
