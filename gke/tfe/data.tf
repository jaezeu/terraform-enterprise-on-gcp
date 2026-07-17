data "terraform_remote_state" "infra" {
  backend = "remote"

  config = {
    organization = "jaz-hashi"
    workspaces = {
      name = "tfe-hvd-gke-infra"
    }
  }
}

locals {
  infra_outputs = data.terraform_remote_state.infra.outputs
  infra_exists  = can(local.infra_outputs.gke_cluster_name)
  infra = {
    project_id                = try(local.infra_outputs.project_id, "unused")
    region                    = try(local.infra_outputs.region, "unused")
    gke_cluster_name          = try(local.infra_outputs.gke_cluster_name, "unused")
    tfe_fqdn                  = try(local.infra_outputs.tfe_fqdn, "unused")
    allowed_ingress_cidrs     = try(local.infra_outputs.allowed_ingress_cidrs, [])
    tfe_load_balancer_ip      = try(local.infra_outputs.tfe_load_balancer_ip, "")
    tfe_service_account_email = try(local.infra_outputs.tfe_service_account_email, "unused")
    tfe_database_host         = try(local.infra_outputs.tfe_database_host, "unused")
    tfe_database_name         = try(local.infra_outputs.tfe_database_name, "tfe")
    tfe_database_user         = try(local.infra_outputs.tfe_database_user, "tfe")
    tfe_redis_host            = try(local.infra_outputs.tfe_redis_host, "unused")
    tfe_redis_password        = try(local.infra_outputs.tfe_redis_password, "")
    tfe_redis_server_ca_certs = try(local.infra_outputs.tfe_redis_server_ca_certs, [])
    tfe_gcs_bucket            = try(local.infra_outputs.tfe_gcs_bucket, "unused")
  }

  tfe_secret_ids = {
    license             = "tfe-license"
    encryption_password = "tfe-encryption-password"
    database_password   = "tfe-database-password"
    tls_cert            = "tfe-tls-cert"
    tls_privkey         = "tfe-tls-privkey"
    tls_ca_bundle       = "tfe-tls-ca-bundle"
  }
}

data "google_client_config" "current" {}

data "google_container_cluster" "tfe" {
  count    = local.infra_exists ? 1 : 0
  project  = local.infra.project_id
  location = local.infra.region
  name     = local.infra.gke_cluster_name
}

data "google_secret_manager_secret_version" "tfe" {
  for_each = local.infra_exists ? local.tfe_secret_ids : {}
  project  = local.infra.project_id
  secret   = each.value
  version  = "latest"
}