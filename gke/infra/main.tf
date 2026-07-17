locals {
  external_dns_namespace       = "external-dns"
  external_dns_service_account = "external-dns"
  tfe_namespace                = "tfe"
  tfe_service_account          = "tfe"
}

resource "google_compute_network" "tfe" {
  name                    = "${var.friendly_name_prefix}-tfe-gke-vpc"
  project                 = var.project_id
  auto_create_subnetworks = false
  routing_mode            = "REGIONAL"
}

resource "google_compute_subnetwork" "gke" {
  name                     = "${var.friendly_name_prefix}-tfe-gke-subnet"
  project                  = var.project_id
  region                   = var.region
  network                  = google_compute_network.tfe.id
  ip_cidr_range            = "10.2.0.0/20"
  private_ip_google_access = true

  secondary_ip_range {
    range_name    = "gke-pods"
    ip_cidr_range = "10.2.128.0/18"
  }

  secondary_ip_range {
    range_name    = "gke-services"
    ip_cidr_range = "10.2.80.0/20"
  }
}

resource "google_compute_router" "gke" {
  name    = "${var.friendly_name_prefix}-tfe-gke-router"
  project = var.project_id
  region  = var.region
  network = google_compute_network.tfe.id
}

resource "google_compute_router_nat" "gke" {
  name                               = "${var.friendly_name_prefix}-tfe-gke-nat"
  project                            = var.project_id
  region                             = var.region
  router                             = google_compute_router.gke.name
  nat_ip_allocate_option             = "AUTO_ONLY"
  source_subnetwork_ip_ranges_to_nat = "ALL_SUBNETWORKS_ALL_IP_RANGES"
}

resource "google_compute_global_address" "private_services" {
  name          = "${var.friendly_name_prefix}-tfe-gke-psa"
  project       = var.project_id
  purpose       = "VPC_PEERING"
  address_type  = "INTERNAL"
  address       = "10.2.240.0"
  prefix_length = 20
  network       = google_compute_network.tfe.id
}

resource "google_service_networking_connection" "private_services" {
  network                 = google_compute_network.tfe.id
  service                 = "servicenetworking.googleapis.com"
  reserved_peering_ranges = [google_compute_global_address.private_services.name]
}

resource "google_container_cluster" "tfe" {
  name     = "${var.friendly_name_prefix}-tfe-gke"
  project  = var.project_id
  location = var.region

  network    = google_compute_network.tfe.id
  subnetwork = google_compute_subnetwork.gke.id

  min_master_version       = var.gke_kubernetes_version
  deletion_protection      = false
  remove_default_node_pool = true
  initial_node_count       = 1
  networking_mode          = "VPC_NATIVE"

  release_channel {
    channel = "REGULAR"
  }

  ip_allocation_policy {
    cluster_secondary_range_name  = "gke-pods"
    services_secondary_range_name = "gke-services"
  }

  private_cluster_config {
    enable_private_nodes    = true
    enable_private_endpoint = false
    master_ipv4_cidr_block  = "10.2.96.0/28"

    master_global_access_config {
      enabled = true
    }
  }

  dynamic "master_authorized_networks_config" {
    for_each = length(var.gke_control_plane_authorized_cidrs) > 0 ? [1] : []

    content {
      dynamic "cidr_blocks" {
        for_each = toset(var.gke_control_plane_authorized_cidrs)

        content {
          cidr_block   = cidr_blocks.value
          display_name = "authorized-${replace(cidr_blocks.value, "/", "-")}"
        }
      }
    }
  }

  workload_identity_config {
    workload_pool = "${var.project_id}.svc.id.goog"
  }

  depends_on = [google_compute_router_nat.gke]
}

resource "google_service_account" "gke_nodes" {
  project      = var.project_id
  account_id   = "${var.friendly_name_prefix}-gke-nodes"
  display_name = "TFE GKE node service account"
}

resource "google_project_iam_member" "gke_node_roles" {
  for_each = toset([
    "roles/artifactregistry.reader",
    "roles/container.defaultNodeServiceAccount",
    "roles/logging.logWriter",
    "roles/monitoring.metricWriter",
    "roles/stackdriver.resourceMetadata.writer",
  ])

  project = var.project_id
  role    = each.value
  member  = "serviceAccount:${google_service_account.gke_nodes.email}"
}

resource "google_container_node_pool" "tfe" {
  name     = "tfe"
  project  = var.project_id
  location = var.region
  cluster  = google_container_cluster.tfe.name

  node_count = 1

  management {
    auto_repair  = true
    auto_upgrade = true
  }

  node_config {
    machine_type    = var.gke_machine_type
    service_account = google_service_account.gke_nodes.email
    oauth_scopes    = ["https://www.googleapis.com/auth/cloud-platform"]

    workload_metadata_config {
      mode = "GKE_METADATA"
    }

    shielded_instance_config {
      enable_integrity_monitoring = true
      enable_secure_boot          = true
    }
  }

  depends_on = [google_project_iam_member.gke_node_roles]
}

module "tfe_gke_hvd" {
  source  = "hashicorp/terraform-enterprise-gke-hvd/google"
  version = "0.1.0"

  project_id           = var.project_id
  friendly_name_prefix = var.friendly_name_prefix
  common_labels        = merge(var.labels, { managed_by = "terraform" })
  tfe_fqdn             = var.tfe_fqdn

  vpc_name = google_compute_network.tfe.name

  create_gke_cluster                   = false
  enable_gke_workload_identity         = true
  tfe_kube_namespace                   = local.tfe_namespace
  tfe_kube_svc_account                 = local.tfe_service_account
  create_helm_overrides_file           = false
  create_tfe_cloud_dns_record          = false
  create_tfe_lb_ip                     = true
  tfe_lb_ip_address_type               = "EXTERNAL"
  tfe_database_password_secret_version = data.google_secret_manager_secret.database_password.secret_id

  redis_transit_encryption_mode = "SERVER_AUTHENTICATION"
  gke_node_type                 = var.gke_machine_type

  depends_on = [
    google_container_node_pool.tfe,
    google_service_networking_connection.private_services,
  ]
}

resource "google_service_account" "external_dns" {
  project      = var.project_id
  account_id   = "${var.friendly_name_prefix}-external-dns"
  display_name = "external-dns for TFE GKE"
}

resource "google_project_iam_member" "external_dns" {
  project = var.project_id
  role    = "roles/dns.admin"
  member  = "serviceAccount:${google_service_account.external_dns.email}"
}

resource "google_service_account_iam_member" "external_dns_workload_identity" {
  service_account_id = google_service_account.external_dns.name
  role               = "roles/iam.workloadIdentityUser"
  member             = "serviceAccount:${var.project_id}.svc.id.goog[${local.external_dns_namespace}/${local.external_dns_service_account}]"
}