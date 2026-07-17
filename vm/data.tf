locals {
  tfe_secret_ids = {
    license             = "tfe-license"
    encryption_password = "tfe-encryption-password"
    database_password   = "tfe-database-password"
    tls_cert            = "tfe-tls-cert"
    tls_privkey         = "tfe-tls-privkey"
    tls_ca_bundle       = "tfe-tls-ca-bundle"
  }
}

data "google_secret_manager_secret" "tfe" {
  for_each  = local.tfe_secret_ids
  project   = var.project_id
  secret_id = each.value
}