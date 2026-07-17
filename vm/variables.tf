variable "project_id" {
  type        = string
  description = "GCP project ID for the VM deployment."
}

variable "region" {
  type        = string
  description = "GCP region for the VM deployment."
  default     = "australia-southeast1"
}

variable "friendly_name_prefix" {
  type        = string
  description = "Lowercase prefix for VM deployment resources; must differ from the GKE prefix."

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{0,15}[a-z0-9]$", var.friendly_name_prefix)) && !strcontains(var.friendly_name_prefix, "tfe")
    error_message = "friendly_name_prefix must be 2-17 lowercase letters, digits, or hyphens, start with a letter, end alphanumeric, and not contain 'tfe'."
  }
}

variable "tfe_fqdn" {
  type        = string
  description = "FQDN for the VM TFE deployment; must differ from the GKE FQDN."

  validation {
    condition     = can(regex("^[a-z0-9]([a-z0-9.-]{0,251}[a-z0-9])?$", var.tfe_fqdn))
    error_message = "tfe_fqdn must be a valid lowercase fully qualified domain name."
  }
}

variable "dns_zone_name" {
  type        = string
  description = "Name of the pre-existing public Cloud DNS managed zone, not its DNS suffix."
}

variable "allowed_ingress_cidrs" {
  type        = list(string)
  description = "Public CIDRs allowed to reach TFE over HTTPS. Include users, VCS, CI, and agents."

  validation {
    condition     = length(var.allowed_ingress_cidrs) > 0 && alltrue([for cidr in var.allowed_ingress_cidrs : can(cidrhost(cidr, 0))])
    error_message = "allowed_ingress_cidrs must contain at least one valid CIDR."
  }
}

variable "container_runtime" {
  type        = string
  description = "Container runtime installed on the TFE VM."
  default     = "docker"

  validation {
    condition     = contains(["docker", "podman"], var.container_runtime)
    error_message = "container_runtime must be docker or podman."
  }
}

variable "gce_machine_type" {
  type        = string
  description = "Compute Engine machine type for the TFE managed instance group."
  default     = "n2-standard-4"
}

variable "tfe_image_tag" {
  type        = string
  description = "Pinned Terraform Enterprise container image tag."
  default     = "v202505-1"
}

variable "labels" {
  type        = map(string)
  description = "Additional labels applied to GCP resources."
  default     = {}
}