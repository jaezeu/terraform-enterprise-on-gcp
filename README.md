# Terraform Enterprise on GCP

Terraform configurations for deploying HashiCorp Terraform Enterprise (TFE) on Google Cloud Platform via the [HashiCorp Validated Design (HVD)](https://developer.hashicorp.com/validated-designs) module. One deployment of TFE on Compute Engine, used for learning and demos.

> **GKE deployment status:** The official `hashicorp/terraform-enterprise-gke-hvd/google` module (v0.1.0, Aug 2024) exists but is **unsuitable** for a fully automated HCP Terraform workspace workflow: it does not use Terraform Kubernetes/Helm providers and instead requires manual post-apply `kubectl` and `helm` CLI steps. Following the stop condition in the problem statement, only the `vm/` deployment is implemented. See [Future work](#future-work).

| Deployment | Directory | Module | HCP TF Workspace |
|---|---|---|---|
| TFE on **GCE VM** | [`vm/`](vm/) | [terraform-enterprise-hvd/google 1.1.0](https://registry.terraform.io/modules/hashicorp/terraform-enterprise-hvd/google/1.1.0) | `tfe-hvd-gcp-vm` |

Every directory is a self-contained, CLI-driven root module with its own HCP Terraform workspace (org `jaz-hashi`, Default Project) and its own state.

```mermaid
flowchart TD
  subgraph HCP["HCP Terraform — CLI-driven workspaces"]
    W1["tfe-hvd-gcp-vm"]
  end

  subgraph SHARED["shared foundation (one-time setup)"]
    WIF["GCP Workload Identity Federation\n(dynamic credentials — no static keys)"]
    SM["Secret Manager  tfe-demo-*\n7 secrets: license · passwords · wildcard TLS"]
    Z["Cloud DNS public managed zone"]
  end

  subgraph GCP["GCP project — TFE on GCE VM"]
    D1["TFE on GCE VM\n(HVD module 1.1.0, single apply)\nCloud SQL · Memorystore · GCS · MIG"]
  end

  W1 -- "impersonate SA per run" --> WIF
  W1 --> D1
  D1 -- "resolve by name" --> SM
  D1 -- "one FQDN,\nwildcard cert" --> Z

  classDef tf fill:#7B42BC,color:#fff,stroke:#5C2D91
  classDef shared fill:#F5C542,color:#1F2937,stroke:#C79A18
  classDef deploy fill:#1A73E8,color:#fff,stroke:#0D47A1
  class W1 tf
  class WIF,SM,Z shared
  class D1 deploy
```

See the per-deployment README:

- **[vm/README.md](vm/README.md)** — TFE on GCE VM with Cloud SQL + Memorystore + GCS; single apply.

---

## Repository layout

```
.
├── vm/             # TFE on GCE VM → workspace tfe-hvd-gcp-vm (single apply)
│   ├── provider.tf #   HCP Terraform cloud block, required providers
│   ├── main.tf     #   VPC, PSA, Cloud Router/NAT, HVD module
│   ├── variables.tf
│   ├── outputs.tf
│   └── README.md
└── scripts/        # shared: create_tfe_secrets.sh (Secret Manager bootstrap)
    ├── create_tfe_secrets.sh
    └── README.md
```

The `vm/` deployment uses its own dedicated VPC (`<friendly_name_prefix>-vpc`) so it can coexist with any future deployments in the same GCP project without routing conflicts. Each deployment has a distinct `friendly_name_prefix` and `tfe_fqdn`.

---

## Workspace variables

Secret resource names are **never** workspace variables. Terraform configs construct secret IDs as `"${secret_prefix}-${suffix}"` (e.g. `tfe-demo-license`) — see [scripts/README.md](scripts/README.md) for the naming rationale.

| Workspace | Terraform variables | Environment variables |
|---|---|---|
| `tfe-hvd-gcp-vm` | `project_id`, `friendly_name_prefix`, `tfe_fqdn`, `cloud_dns_managed_zone_name` | `TFC_GCP_PROVIDER_AUTH=true`, `TFC_GCP_RUN_SERVICE_ACCOUNT_EMAIL`, `TFC_GCP_WORKLOAD_PROVIDER_NAME` |

---

## Setting up from a fresh clone

Everything a new person needs, in order. Steps 1–6 are one-time platform setup.

### 1. Prerequisites

| Thing | Where to get it |
|---|---|
| GCP project with billing enabled | GCP Console or your cloud team |
| HCP Terraform organization | [app.terraform.io](https://app.terraform.io) — free tier works |
| TFE license (`.hclic`) | Your HashiCorp account team |
| Delegated Cloud DNS public managed zone | One zone serves all deployments — must be **delegated** (NS records at your registrar), not just created |
| CLI tools | `terraform` (≥ 1.9), `gcloud`, `openssl` |

### 2. Enable required GCP APIs

```bash
gcloud services enable \
  compute.googleapis.com \
  container.googleapis.com \
  sqladmin.googleapis.com \
  redis.googleapis.com \
  secretmanager.googleapis.com \
  dns.googleapis.com \
  iam.googleapis.com \
  iamcredentials.googleapis.com \
  cloudresourcemanager.googleapis.com \
  servicenetworking.googleapis.com \
  --project=<YOUR_PROJECT_ID>
```

### 3. GCP Workload Identity Federation for HCP Terraform (one-time, run locally)

HCP Terraform uses **Workload Identity Federation** to authenticate to GCP without static service account keys. On each plan/apply, HCP Terraform presents a JWT to GCP's STS endpoint and exchanges it for a short-lived access token — no credentials are ever stored in the workspace.

This differs from the AWS companion repository's pattern: instead of an IAM OIDC provider + `sts:AssumeRoleWithWebIdentity`, GCP uses a **Workload Identity Pool** with an OIDC provider that maps JWT claims to a principal set, then a service account impersonation binding (`roles/iam.workloadIdentityUser`). The end result is the same: ephemeral, per-run credentials with no static keys.

Run the following Terraform locally (with your own GCP credentials) to bootstrap the WIF resources:

```hcl
# bootstrap/main.tf — run locally once with: terraform init && terraform apply
# Store state here or in a GCS bucket; do NOT store it in an HCP Terraform workspace.

terraform {
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 6.6"
    }
  }
}

provider "google" {
  project = "<YOUR_PROJECT_ID>"
}

locals {
  tfc_org = "jaz-hashi"
}

# Workload Identity Pool
resource "google_iam_workload_identity_pool" "tfc" {
  workload_identity_pool_id = "tfc-pool"
  display_name              = "HCP Terraform"
  description               = "WIF pool for HCP Terraform dynamic credentials"
}

# OIDC provider for app.terraform.io
resource "google_iam_workload_identity_pool_provider" "tfc" {
  workload_identity_pool_id          = google_iam_workload_identity_pool.tfc.workload_identity_pool_id
  workload_identity_pool_provider_id = "tfc-provider"
  display_name                       = "HCP Terraform OIDC"
  description                        = "OIDC provider for HCP Terraform (app.terraform.io)"

  oidc {
    issuer_uri = "https://app.terraform.io"
    # audience defaults to the pool provider resource name when omitted
  }

  attribute_mapping = {
    "google.subject"                        = "assertion.sub"
    "attribute.terraform_run_phase"         = "assertion.terraform_run_phase"
    "attribute.terraform_workspace_name"    = "assertion.terraform_workspace_name"
    "attribute.terraform_organization_name" = "assertion.terraform_organization_name"
  }

  # Scope to the jaz-hashi org — prevents other HCP TF orgs from using this pool
  attribute_condition = "assertion.terraform_organization_name == \"${local.tfc_org}\""
}

# Service account for Terraform runs
resource "google_service_account" "tfc" {
  account_id   = "tfc-runner"
  display_name = "HCP Terraform runner"
  description  = "Impersonated by HCP Terraform workspaces via WIF"
}

# demo-grade: roles/editor — scope down to least privilege for real use
resource "google_project_iam_member" "tfc_editor" {
  project = "<YOUR_PROJECT_ID>"
  role    = "roles/editor"
  member  = "serviceAccount:${google_service_account.tfc.email}"
}

# Allow the WIF pool principal set (scoped to jaz-hashi org) to impersonate the SA
resource "google_service_account_iam_member" "tfc_wif" {
  service_account_id = google_service_account.tfc.name
  role               = "roles/iam.workloadIdentityUser"
  member             = "principalSet://iam.googleapis.com/${google_iam_workload_identity_pool.tfc.name}/attribute.terraform_organization_name/${local.tfc_org}"
}

output "tfc_service_account_email" {
  description = "Set as TFC_GCP_RUN_SERVICE_ACCOUNT_EMAIL in every workspace."
  value       = google_service_account.tfc.email
}

output "tfc_workload_provider_name" {
  description = "Set as TFC_GCP_WORKLOAD_PROVIDER_NAME in every workspace."
  value       = google_iam_workload_identity_pool_provider.tfc.name
}
```

After apply, note the two outputs — you will set them as environment variables on each workspace in step 5.

### 4. Point the code at your org

- Change `organization` in `vm/provider.tf`'s `cloud {}` block if your HCP Terraform org is not `jaz-hashi`.
- Change `region` in `vm/provider.tf`'s `provider "google"` blocks if needed (default `us-central1`).

### 5. Create the workspace

In your HCP Terraform org: **Projects & workspaces → New workspace → CLI-Driven Workflow** (no VCS connection). Create:

- `tfe-hvd-gcp-vm`

Then set variables on the workspace:

**Terraform variables:**

| Variable | Value |
|---|---|
| `project_id` | Your GCP project ID |
| `friendly_name_prefix` | e.g. `tfe-demo-vm` |
| `tfe_fqdn` | e.g. `tfe-vm.example.com` |
| `cloud_dns_managed_zone_name` | Name of your Cloud DNS zone (optional) |

**Environment variables (sensitive):**

| Variable | Value |
|---|---|
| `TFC_GCP_PROVIDER_AUTH` | `true` |
| `TFC_GCP_RUN_SERVICE_ACCOUNT_EMAIL` | From bootstrap output `tfc_service_account_email` |
| `TFC_GCP_WORKLOAD_PROVIDER_NAME` | From bootstrap output `tfc_workload_provider_name` |

### 6. Authenticate locally

```bash
terraform login          # HCP Terraform token (for workspace init/plan/apply)
gcloud auth login        # only needed for running scripts/create_tfe_secrets.sh
```

Terraform runs in the workspace use WIF (step 3) — local `gcloud` auth is **not** used for remote runs.

### 7. Create the shared TFE secrets (once)

```bash
export TFE_DNS_ZONE="example.com"
export GCP_PROJECT_ID="your-gcp-project"
export SECRET_PREFIX="tfe-demo"
export TFE_LICENSE_PATH="/path/to/terraform.hclic"

./scripts/create_tfe_secrets.sh
```

Creates all seven secrets in Secret Manager. All deployments resolve them by name — no secret IDs or resource paths are copied into workspace variables. See [scripts/README.md](scripts/README.md) for details. **Secrets must exist before the first `terraform apply`.**

### 8. Deploy

```bash
# TFE on GCE VM — one apply
cd vm
terraform init
terraform apply
```

Monitor startup (~5–10 min) via IAP SSH:

```bash
gcloud compute ssh <instance-name> --tunnel-through-iap --project=<project-id>
tail -f /var/log/tfe-cloud-init.log
```

### 9. Teardown

```bash
cd vm
terraform destroy
```

### 10. Cost warning

Running this deployment incurs GCP charges:

| Resource | Approximate cost |
|---|---|
| GCE instance (n2-standard-4) | ~$150/month |
| Cloud SQL for PostgreSQL (db-perf-optimized-N-4, REGIONAL HA) | ~$300–400/month |
| Memorystore for Redis (6 GB, STANDARD_HA) | ~$150/month |
| Cloud NAT | ~$30/month + data processing |
| GCS bucket | Minimal (storage + operations) |

**Destroy when not actively demoing.** Total cost while running: **~$600–750/month**.

---

## Future work

- **OpenShift UPI on GCP:** A self-managed OpenShift 4 cluster on GCP (using Installer-Provisioned Infrastructure or User-Provisioned Infrastructure) with TFE deployed via the `openshift/tfe/` pattern from the AWS companion repository. Not implemented in this repository.
- **GKE deployment:** Once `hashicorp/terraform-enterprise-gke-hvd/google` supports Terraform-native Helm/Kubernetes providers (eliminating the manual kubectl/helm post-step requirement), a layered `gke/infra` → `gke/addons` → `gke/tfe` workspace pattern can be implemented. Currently unsuitable for HCP Terraform workspace automation.