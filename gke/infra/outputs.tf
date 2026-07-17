output "project_id" {
  description = "GCP project containing the GKE deployment."
  value       = var.project_id
}

output "region" {
  description = "GCP region containing the GKE deployment."
  value       = var.region
}

output "gke_cluster_name" {
  description = "Name of the GKE cluster."
  value       = google_container_cluster.tfe.name
}

output "tfe_fqdn" {
  description = "FQDN consumed by the TFE and external-dns layers."
  value       = var.tfe_fqdn
}

output "dns_zone_name" {
  description = "Cloud DNS suffix used by the external-dns domain filter."
  value       = trimsuffix(data.google_dns_managed_zone.tfe.dns_name, ".")
}

output "external_dns_service_account_email" {
  description = "Google service account impersonated by the external-dns KSA."
  value       = google_service_account.external_dns.email
}

output "allowed_ingress_cidrs" {
  description = "CIDRs allowed to reach the TFE LoadBalancer Service."
  value       = var.allowed_ingress_cidrs
}

output "tfe_load_balancer_ip" {
  description = "Reserved external IP assigned to the TFE LoadBalancer Service."
  value       = module.tfe_gke_hvd.tfe_lb_ip_address
}

output "tfe_service_account_email" {
  description = "Google service account impersonated by the TFE KSA for GCS."
  value       = module.tfe_gke_hvd.tfe_service_account_email
}

output "tfe_database_host" {
  description = "Cloud SQL private IP and port."
  value       = module.tfe_gke_hvd.tfe_database_host
}

output "tfe_database_name" {
  description = "Cloud SQL database name."
  value       = "tfe"
}

output "tfe_database_user" {
  description = "Cloud SQL database user."
  value       = "tfe"
}

output "tfe_redis_host" {
  description = "Memorystore host and TLS port."
  value       = module.tfe_gke_hvd.tfe_redis_host
}

output "tfe_redis_password" {
  description = "Memorystore auth string."
  value       = module.tfe_gke_hvd.tfe_redis_password
  sensitive   = true
}

output "tfe_redis_server_ca_certs" {
  description = "Memorystore server CA certificates."
  value       = module.tfe_gke_hvd.redis_server_ca_certs
  sensitive   = true
}

output "tfe_gcs_bucket" {
  description = "GCS bucket used by TFE object storage."
  value       = module.tfe_gke_hvd.tfe_object_storage_google_bucket
}