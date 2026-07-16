# ---------------------------------------------------------------------------
# Networking — dedicated VPC for the vm/ deployment
# ---------------------------------------------------------------------------
resource "google_compute_network" "tfe" {
  name                    = "${var.friendly_name_prefix}-vpc"
  project                 = var.project_id
  auto_create_subnetworks = false
  description             = "VPC network for TFE on GCE (${var.friendly_name_prefix})"
}

# VM subnet — Private Google Access enabled so GCE instances can reach Google
# APIs (Secret Manager, GCS, etc.) without a public IP.
resource "google_compute_subnetwork" "tfe_vm" {
  name                     = "${var.friendly_name_prefix}-vm-subnet"
  project                  = var.project_id
  region                   = var.region
  network                  = google_compute_network.tfe.id
  ip_cidr_range            = var.vm_subnet_cidr
  private_ip_google_access = true
  description              = "Subnet for TFE GCE VM instances (${var.friendly_name_prefix})"
}

# ---------------------------------------------------------------------------
# Private Service Access (PSA) — required for Cloud SQL private IP and
# Memorystore PRIVATE_SERVICE_ACCESS connect mode.
# ---------------------------------------------------------------------------
resource "google_compute_global_address" "psa" {
  name          = "${var.friendly_name_prefix}-psa-range"
  project       = var.project_id
  purpose       = "VPC_PEERING"
  address_type  = "INTERNAL"
  prefix_length = 16
  network       = google_compute_network.tfe.id
  address       = var.psa_ip_cidr
  description   = "PSA reserved range for TFE managed services (Cloud SQL, Memorystore)"
}

resource "google_service_networking_connection" "psa" {
  network                 = google_compute_network.tfe.id
  service                 = "servicenetworking.googleapis.com"
  reserved_peering_ranges = [google_compute_global_address.psa.name]

  depends_on = [google_compute_global_address.psa]
}

# ---------------------------------------------------------------------------
# Cloud Router + NAT — lets GCE instances (no public IP) reach the internet
# for container image pulls from images.releases.hashicorp.com.
# ---------------------------------------------------------------------------
resource "google_compute_router" "tfe" {
  name    = "${var.friendly_name_prefix}-router"
  project = var.project_id
  region  = var.region
  network = google_compute_network.tfe.id

  description = "Cloud Router for TFE GCE NAT egress (${var.friendly_name_prefix})"
}

resource "google_compute_router_nat" "tfe" {
  name                               = "${var.friendly_name_prefix}-nat"
  project                            = var.project_id
  router                             = google_compute_router.tfe.name
  region                             = var.region
  nat_ip_allocate_option             = "AUTO_ONLY"
  source_subnetwork_ip_ranges_to_nat = "ALL_SUBNETWORKS_ALL_IP_RANGES"
}

# ---------------------------------------------------------------------------
# TFE on GCE — HashiCorp Validated Design module
# Pinned to the exact latest published version: 1.1.0 (2026-04-24)
# https://registry.terraform.io/modules/hashicorp/terraform-enterprise-hvd/google/1.1.0
# ---------------------------------------------------------------------------
module "tfe" {
  source  = "hashicorp/terraform-enterprise-hvd/google"
  version = "1.1.0"

  # --- Naming ---
  friendly_name_prefix = var.friendly_name_prefix
  project_id           = var.project_id
  region               = var.region

  # --- Networking (pre-created above) ---
  vpc_network_name = google_compute_network.tfe.name
  vm_subnet_name   = google_compute_subnetwork.tfe_vm.name

  # --- External load balancer (public IP for demo accessibility) ---
  # lb_subnet_name must be null when lb_is_internal = false (module requirement)
  lb_is_internal = false

  # --- FQDN ---
  tfe_fqdn = var.tfe_fqdn

  # --- Cloud DNS record (created when zone name is supplied) ---
  create_tfe_cloud_dns_record = var.cloud_dns_managed_zone_name != null
  cloud_dns_managed_zone_name = var.cloud_dns_managed_zone_name

  # --- Secrets — resolved by name from secret_prefix; no full resource paths ---
  # GCP Secret Manager names use hyphens (no '/'); see scripts/README.md.
  tfe_license_secret_id             = "${var.secret_prefix}-license"
  tfe_encryption_password_secret_id = "${var.secret_prefix}-encryption-password"
  tfe_database_password_secret_id   = "${var.secret_prefix}-database-password"
  tfe_tls_cert_secret_id            = "${var.secret_prefix}-tls-cert"
  tfe_tls_privkey_secret_id         = "${var.secret_prefix}-tls-privkey"
  tfe_tls_ca_bundle_secret_id       = "${var.secret_prefix}-tls-ca-bundle"

  # --- Demo teardown settings (set gcs_force_destroy = false for production) ---
  gcs_force_destroy              = true
  postgres_deletetion_protection = false # note: module uses this spelling

  # --- Labels (applied by the module to all resources it creates) ---
  common_labels = var.common_labels

  depends_on = [google_service_networking_connection.psa]
}
