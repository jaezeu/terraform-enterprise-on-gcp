resource "google_compute_network" "tfe" {
  name                    = "${var.friendly_name_prefix}-tfe-vm-vpc"
  project                 = var.project_id
  auto_create_subnetworks = false
  routing_mode            = "REGIONAL"
}

resource "google_compute_subnetwork" "vm" {
  name                     = "${var.friendly_name_prefix}-tfe-vm-subnet"
  project                  = var.project_id
  region                   = var.region
  network                  = google_compute_network.tfe.id
  ip_cidr_range            = "10.3.1.0/24"
  private_ip_google_access = true
}

resource "google_compute_global_address" "private_services" {
  name          = "${var.friendly_name_prefix}-tfe-vm-psa"
  project       = var.project_id
  purpose       = "VPC_PEERING"
  address_type  = "INTERNAL"
  address       = "10.3.240.0"
  prefix_length = 20
  network       = google_compute_network.tfe.id
}

resource "google_service_networking_connection" "private_services" {
  network                 = google_compute_network.tfe.id
  service                 = "servicenetworking.googleapis.com"
  reserved_peering_ranges = [google_compute_global_address.private_services.name]
}

module "tfe_hvd" {
  source  = "hashicorp/terraform-enterprise-hvd/google"
  version = "1.1.0"

  project_id           = var.project_id
  region               = var.region
  friendly_name_prefix = var.friendly_name_prefix
  common_labels        = merge(var.labels, { managed_by = "terraform" })

  vpc_network_name = google_compute_network.tfe.name
  vm_subnet_name   = google_compute_subnetwork.vm.name

  lb_is_internal             = false
  cidr_allow_ingress_tfe_443 = var.allowed_ingress_cidrs

  create_tfe_cloud_dns_record = true
  cloud_dns_managed_zone_name = var.dns_zone_name
  tfe_fqdn                    = var.tfe_fqdn

  tfe_license_secret_id             = data.google_secret_manager_secret.tfe["license"].secret_id
  tfe_encryption_password_secret_id = data.google_secret_manager_secret.tfe["encryption_password"].secret_id
  tfe_database_password_secret_id   = data.google_secret_manager_secret.tfe["database_password"].secret_id
  tfe_tls_cert_secret_id            = data.google_secret_manager_secret.tfe["tls_cert"].secret_id
  tfe_tls_privkey_secret_id         = data.google_secret_manager_secret.tfe["tls_privkey"].secret_id
  tfe_tls_ca_bundle_secret_id       = data.google_secret_manager_secret.tfe["tls_ca_bundle"].secret_id

  container_runtime = var.container_runtime
  gce_machine_type  = var.gce_machine_type
  tfe_image_tag     = var.tfe_image_tag
  tfe_tls_enforce   = true

  gcs_versioning_enabled = true

  depends_on = [google_service_networking_connection.private_services]
}