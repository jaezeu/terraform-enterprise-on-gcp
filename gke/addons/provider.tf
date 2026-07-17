terraform {
  required_version = ">= 1.9"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 6.6"
    }
    helm = {
      source  = "hashicorp/helm"
      version = "~> 3.1"
    }
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 2.38"
    }
  }

  cloud {
    organization = "jaz-hashi"
    workspaces {
      name = "tfe-hvd-gke-addons"
    }
  }
}

provider "google" {
  project = local.infra.project_id
  region  = local.infra.region
}

provider "kubernetes" {
  host                   = try("https://${data.google_container_cluster.tfe[0].endpoint}", "https://127.0.0.1")
  token                  = data.google_client_config.current.access_token
  cluster_ca_certificate = try(base64decode(data.google_container_cluster.tfe[0].master_auth[0].cluster_ca_certificate), "")
}

provider "helm" {
  kubernetes = {
    host                   = try("https://${data.google_container_cluster.tfe[0].endpoint}", "https://127.0.0.1")
    token                  = data.google_client_config.current.access_token
    cluster_ca_certificate = try(base64decode(data.google_container_cluster.tfe[0].master_auth[0].cluster_ca_certificate), "")
  }
}