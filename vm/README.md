# TFE on GCE VM (`vm/`)

Deploys Terraform Enterprise on a GCP Compute Engine Managed Instance Group (MIG) using the official [HashiCorp Validated Design module](https://registry.terraform.io/modules/hashicorp/terraform-enterprise-hvd/google/1.1.0). Single `terraform apply` provisions networking, Cloud SQL for PostgreSQL, Memorystore for Redis, a GCS bucket, the MIG, and an external load balancer.

**HCP Terraform workspace:** `tfe-hvd-gcp-vm` (org `jaz-hashi`, Default Project)

---

## Architecture overview

```
Internet → External LB (public IP) → GCE MIG (TFE container)
                                          │
                                          ├── Cloud SQL for PostgreSQL (private IP via PSA)
                                          ├── Memorystore for Redis   (private IP via PSA)
                                          └── GCS bucket (Private Google Access)
```

All managed services communicate through Private Service Access (PSA) — no public endpoints for the database or cache. GCE instances reach Google APIs and the HashiCorp container registry via Cloud NAT.

---

## Prerequisites

| Requirement | Notes |
|---|---|
| GCP project with billing enabled | Set `project_id` workspace variable |
| APIs enabled | See root README `gcloud services enable` one-liner |
| HCP Terraform org `jaz-hashi` | CLI-driven workspace `tfe-hvd-gcp-vm` |
| TFE license (`.hclic`) | Stored in Secret Manager by `scripts/create_tfe_secrets.sh` |
| Delegated Cloud DNS public managed zone | Optional but needed for automatic DNS A record; required for TLS to resolve |
| GCP Workload Identity Federation configured | See root README bootstrap HCL |
| All 7 secrets created in Secret Manager | `scripts/create_tfe_secrets.sh` |

---

## Module source

| Module | Version | Registry |
|---|---|---|
| `hashicorp/terraform-enterprise-hvd/google` | **1.1.0** | [registry.terraform.io](https://registry.terraform.io/modules/hashicorp/terraform-enterprise-hvd/google/1.1.0) |

---

## Usage

```bash
cd vm

# First time: ensure workspace variables are set (see Workspace variables below)
# then authenticate locally:
terraform login

terraform init
terraform apply
```

After `apply`, monitor TFE startup (5–10 min):

```bash
# SSH via IAP (default; firewall rule created by module)
gcloud compute ssh <instance-name> --tunnel-through-iap --project=<project-id>

# Follow startup logs
tail -f /var/log/tfe-cloud-init.log
# or
journalctl -xu google-startup-scripts -f
```

When logs show `tfe_startup_script finished successfully!`, check TFE health:

```bash
cd /etc/tfe
sudo docker compose exec tfe tfe-health-check-status
```

Then follow [HashiCorp's first admin guide](https://developer.hashicorp.com/terraform/enterprise/flexible-deployments/install/initial-admin-user) to create the initial admin user.

---

## Workspace variables

Set these in the `tfe-hvd-gcp-vm` HCP Terraform workspace **before** running `terraform apply`.

### Terraform variables

| Variable | Required | Default | Description |
|---|---|---|---|
| `project_id` | **yes** | — | GCP project ID |
| `region` | no | `us-central1` | GCP region for all resources |
| `friendly_name_prefix` | **yes** | — | Short prefix for resource names (e.g. `tfe-demo-vm`) |
| `tfe_fqdn` | **yes** | — | FQDN for TFE (e.g. `tfe-vm.example.com`) |
| `secret_prefix` | no | `tfe-demo` | Prefix for Secret Manager secret names |
| `cloud_dns_managed_zone_name` | no | `null` | Cloud DNS zone name for automatic DNS record |
| `vm_subnet_cidr` | no | `10.0.1.0/24` | CIDR for GCE VM subnet |
| `psa_ip_cidr` | no | `10.100.0.0` | Starting IP of PSA /16 reserved range |
| `common_labels` | no | `{}` | Labels applied to directly-managed resources |

### Environment variables (dynamic credentials)

| Variable | Value |
|---|---|
| `TFC_GCP_PROVIDER_AUTH` | `true` |
| `TFC_GCP_RUN_SERVICE_ACCOUNT_EMAIL` | Email of the GCP service account |
| `TFC_GCP_WORKLOAD_PROVIDER_NAME` | Full resource name of the workload identity pool provider |

---

## Outputs

| Output | Description |
|---|---|
| `tfe_url` | URL of the TFE application |
| `tfe_lb_ip_address` | Public IP of the load balancer |
| `tfe_create_initial_admin_user_url` | URL for first-admin creation |
| `vpc_network_name` | VPC network name |
| `vm_subnet_name` | GCE VM subnet name |
| `tfe_database_instance_id` | Cloud SQL instance ID |
| `tfe_object_storage_google_bucket` | GCS bucket name |

---

## Teardown

```bash
cd vm
terraform destroy
```

> ⚠️ `terraform destroy` removes all resources including the Cloud SQL instance (no final snapshot — demo setting). Ensure TFE data is no longer needed before destroying.

---

## Caveats

- **PSA peering:** The `google_service_networking_connection` creates a VPC peering to Google's service network. Destroy order is managed by Terraform's dependency graph, but if destroy fails on the PSA connection, manually delete the peering in the GCP Console before retrying.
- **DNS propagation:** If `cloud_dns_managed_zone_name` is provided, TFE's FQDN resolves automatically once the A record is created. Allow a few minutes for DNS propagation.
- **TFE startup time:** Allow 5–10 minutes after `terraform apply` completes for the GCE startup script to finish installing and starting TFE.
- **External LB:** This deployment uses an external load balancer (`lb_is_internal = false`) for demo accessibility. For production, set `lb_is_internal = true` and provide `lb_subnet_name`.
