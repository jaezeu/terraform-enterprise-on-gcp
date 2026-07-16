output "tfe_url" {
  description = "URL of the TFE application. Navigate here after the startup script completes."
  value       = module.tfe.tfe_url
}

output "tfe_lb_ip_address" {
  description = "Public IP address of the TFE load balancer. Use this for DNS if not using Cloud DNS record creation."
  value       = module.tfe.tfe_lb_ip_address
}

output "tfe_create_initial_admin_user_url" {
  description = "URL to create the TFE initial admin user (requires IACT token)."
  value       = module.tfe.tfe_create_initial_admin_user_url
}

output "vpc_network_name" {
  description = "Name of the VPC network created for the vm/ TFE deployment."
  value       = google_compute_network.tfe.name
}

output "vm_subnet_name" {
  description = "Name of the GCE VM subnet."
  value       = google_compute_subnetwork.tfe_vm.name
}

output "tfe_database_instance_id" {
  description = "ID of the Cloud SQL for PostgreSQL instance."
  value       = module.tfe.tfe_database_instance_id
}

output "tfe_object_storage_google_bucket" {
  description = "Name of the GCS bucket used by TFE for object storage."
  value       = module.tfe.tfe_object_storage_google_bucket
}
