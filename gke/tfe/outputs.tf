output "tfe_url" {
  description = "HTTPS URL of the GKE TFE deployment."
  value       = local.infra_exists ? "https://${local.infra.tfe_fqdn}" : null
}