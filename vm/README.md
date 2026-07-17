# Terraform Enterprise on Compute Engine

This root deploys a complete TFE demo in one HCP Terraform workspace, `tfe-hvd-gcp-vm`. It creates a dedicated `10.3.0.0/16` VPC, Private Service Access, a Compute Engine managed instance group, public regional load balancer, Cloud SQL for PostgreSQL, Memorystore, GCS, and the Cloud DNS record through module `hashicorp/terraform-enterprise-hvd/google` `1.1.0`.

## Variables

| Variable | Required | Notes |
|---|---|---|
| `project_id` | yes | target GCP project ID |
| `friendly_name_prefix` | yes | 2-17 lowercase characters; no `tfe`; keep distinct from GKE |
| `tfe_fqdn` | yes | VM-specific hostname in the delegated zone |
| `dns_zone_name` | yes | Cloud DNS managed-zone resource name |
| `allowed_ingress_cidrs` | yes | users, VCS webhooks, CI, and agents that require HTTPS access |
| `region` | no | defaults to `australia-southeast1` |
| `gce_machine_type` | no | defaults to Registry-verified `n2-standard-4` |
| `tfe_image_tag` | no | defaults to pinned `v202505-1` |

The six fixed Secret Manager names must exist before apply. See the root README and [`../scripts/README.md`](../scripts/README.md).

## Operations

```sh
terraform init
terraform plan
terraform apply

curl --fail --show-error "https://<tfe-fqdn>/_health_check"
gcloud compute forwarding-rules list --regions australia-southeast1
gcloud dns record-sets list --zone "<zone-resource-name>"
```

Use IAP for shell access; no public SSH CIDR is configured. Follow module startup logs on an instance with `journalctl -u google-startup-scripts -f` or `/var/log/tfe-cloud-init.log`.

## Security limits

This is a public, single-instance demo. It lacks private ingress, WAF, tested HA/DR, monitoring, customer-managed encryption keys, and automated certificate rotation. Secrets and generated backing-service credentials are present in encrypted state.

Module `1.1.0` unconditionally creates `google_service_account_key.tfe`. The key is stored in state even though the VM has an attached service account. Treat this as a production blocker; use a fixed upstream release or a reviewed fork that removes key creation before production.