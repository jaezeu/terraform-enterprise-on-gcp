variable "tfe_image_tag" {
  type        = string
  description = "Pinned Terraform Enterprise container image tag. Review the supported chart pairing before changing it."
  default     = "v202505-1"
}