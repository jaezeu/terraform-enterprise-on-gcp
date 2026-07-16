variable "project_id" {
  type        = string
  description = "GCP project ID to deploy TFE in. Must have billing enabled."
}

variable "region" {
  type        = string
  description = "GCP region for all resources (e.g. 'us-central1')."
  default     = "us-central1"
}

variable "friendly_name_prefix" {
  type        = string
  description = "Prefix for uniquely naming all GCP resources. Typically an environment name or short project name (e.g. 'tfe-demo-vm')."

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{0,18}[a-z0-9]$", var.friendly_name_prefix))
    error_message = "friendly_name_prefix must be 2-20 characters, lowercase letters, digits, and hyphens only, and must start with a letter."
  }
}

variable "tfe_fqdn" {
  type        = string
  description = "Fully qualified domain name (FQDN) for TFE (e.g. 'tfe-vm.example.com'). Must resolve to the load balancer IP and be covered by the wildcard TLS certificate."

  validation {
    condition     = can(regex("^[a-z0-9]([a-z0-9-\\.]{0,251}[a-z0-9])?$", var.tfe_fqdn))
    error_message = "tfe_fqdn must be a valid fully qualified domain name."
  }
}

variable "secret_prefix" {
  type        = string
  description = "Prefix for Secret Manager secret names, matching SECRET_PREFIX in scripts/create_tfe_secrets.sh (e.g. 'tfe-demo'). Secret IDs are constructed as '<prefix>-<suffix>', never as full resource paths. GCP Secret Manager names cannot contain '/'."
  default     = "tfe-demo"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,30}[a-z0-9]$", var.secret_prefix))
    error_message = "secret_prefix must be 3-32 lowercase letters, digits, and hyphens, starting with a letter."
  }
}

variable "cloud_dns_managed_zone_name" {
  type        = string
  description = "Name of the existing Cloud DNS public managed zone to create the TFE DNS A record in. Set to null to skip DNS record creation (you must manage DNS manually). One zone serves both vm/ and any future deployments."
  default     = null
}

variable "vm_subnet_cidr" {
  type        = string
  description = "CIDR range for the GCE VM subnet. Must not overlap with psa_ip_range or other subnets in the project."
  default     = "10.0.1.0/24"
}

variable "psa_ip_cidr" {
  type        = string
  description = "Starting IP address for the Private Service Access (PSA) reserved range (prefix length /16). Used by Cloud SQL for PostgreSQL and Memorystore for Redis for private connectivity."
  default     = "10.100.0.0"
}

variable "common_labels" {
  type        = map(string)
  description = "Common labels to apply to all GCP resources created directly by this root module (not passed to the HVD module)."
  default     = {}
}
