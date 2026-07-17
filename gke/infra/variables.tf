variable "project_id" {
  type        = string
  description = "GCP project ID for the GKE deployment."
}

variable "region" {
  type        = string
  description = "GCP region for the GKE deployment."
  default     = "australia-southeast1"
}

variable "friendly_name_prefix" {
  type        = string
  description = "Lowercase prefix for GKE resources; must differ from the VM prefix."

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{0,15}[a-z0-9]$", var.friendly_name_prefix)) && !strcontains(var.friendly_name_prefix, "tfe")
    error_message = "friendly_name_prefix must be 2-17 lowercase letters, digits, or hyphens, start with a letter, end alphanumeric, and not contain 'tfe'."
  }
}

variable "tfe_fqdn" {
  type        = string
  description = "FQDN for the GKE TFE deployment; must differ from the VM FQDN."

  validation {
    condition     = can(regex("^[a-z0-9]([a-z0-9.-]{0,251}[a-z0-9])?$", var.tfe_fqdn))
    error_message = "tfe_fqdn must be a valid lowercase fully qualified domain name."
  }
}

variable "dns_zone_name" {
  type        = string
  description = "Name of the pre-existing public Cloud DNS managed zone."
}

variable "gke_kubernetes_version" {
  type        = string
  description = "Initial GKE control-plane version available in the selected region and REGULAR channel. The node pool inherits it at creation and then follows channel auto-upgrades. Verify with gcloud container get-server-config."

  validation {
    condition     = can(regex("^1\\.[0-9]+(\\.[0-9]+(-gke\\.[0-9]+)?)?$", var.gke_kubernetes_version))
    error_message = "gke_kubernetes_version must look like 1.33 or 1.33.5-gke.1201000."
  }
}

variable "gke_machine_type" {
  type        = string
  description = "Compute Engine machine type for GKE nodes. Must leave capacity beyond the TFE chart's 4 vCPU and 8 GiB requests for GKE system reservations."
  default     = "e2-standard-8"
}

variable "gke_control_plane_authorized_cidrs" {
  type        = list(string)
  description = "CIDRs allowed to reach the public GKE endpoint. Leave empty for HCP Terraform hosted runs; use a private agent to restrict it."
  default     = []

  validation {
    condition     = alltrue([for cidr in var.gke_control_plane_authorized_cidrs : can(cidrhost(cidr, 0))])
    error_message = "Every GKE control-plane allowlist entry must be a valid CIDR."
  }
}

variable "allowed_ingress_cidrs" {
  type        = list(string)
  description = "Public CIDRs allowed to reach the TFE LoadBalancer Service."

  validation {
    condition     = length(var.allowed_ingress_cidrs) > 0 && alltrue([for cidr in var.allowed_ingress_cidrs : can(cidrhost(cidr, 0))])
    error_message = "allowed_ingress_cidrs must contain at least one valid CIDR."
  }
}

variable "labels" {
  type        = map(string)
  description = "Additional labels applied to GCP resources."
  default     = {}
}