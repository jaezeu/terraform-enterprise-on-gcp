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
    project_id                         = try(local.infra_outputs.project_id, "unused")
    region                             = try(local.infra_outputs.region, "unused")
    gke_cluster_name                   = try(local.infra_outputs.gke_cluster_name, "unused")
    dns_zone_name                      = try(local.infra_outputs.dns_zone_name, "unused")
    external_dns_service_account_email = try(local.infra_outputs.external_dns_service_account_email, "unused")
  }
}

data "google_client_config" "current" {}

data "google_container_cluster" "tfe" {
  count    = local.infra_exists ? 1 : 0
  project  = local.infra.project_id
  location = local.infra.region
  name     = local.infra.gke_cluster_name
}