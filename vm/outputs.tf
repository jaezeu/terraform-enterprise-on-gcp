output "tfe_url" {
  description = "HTTPS URL of the TFE deployment."
  value       = module.tfe_hvd.tfe_url
}

output "tfe_load_balancer_ip" {
  description = "Public IP address of the TFE regional load balancer."
  value       = module.tfe_hvd.tfe_lb_ip_address
}

output "tfe_database_instance_id" {
  description = "Cloud SQL for PostgreSQL instance ID."
  value       = module.tfe_hvd.tfe_database_instance_id
}

output "tfe_gcs_bucket" {
  description = "GCS bucket used for TFE object storage."
  value       = module.tfe_hvd.tfe_object_storage_google_bucket
}