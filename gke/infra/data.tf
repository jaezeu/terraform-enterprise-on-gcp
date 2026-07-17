data "google_secret_manager_secret" "database_password" {
  project   = var.project_id
  secret_id = "tfe-database-password"
}

data "google_dns_managed_zone" "tfe" {
  project = var.project_id
  name    = var.dns_zone_name
}