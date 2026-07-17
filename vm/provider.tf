terraform {
  required_version = ">= 1.9"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 6.6"
    }
    google-beta = {
      source  = "hashicorp/google-beta"
      version = "~> 6.6"
    }
  }

  cloud {
    organization = "jaz-hashi"
    workspaces {
      name = "tfe-hvd-gcp-vm"
    }
  }
}

provider "google" {
  project = var.project_id
  region  = var.region
}

provider "google-beta" {
  project = var.project_id
  region  = var.region
}