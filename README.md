# Terraform Enterprise on GCP

Terraform configurations for deploying HashiCorp Terraform Enterprise (TFE) on GCP two ways: Compute Engine and GKE. Both are learning/demo deployments built around HashiCorp Validated Design modules and run from CLI-driven HCP Terraform workspaces in the `jaz-hashi` organization.

| Deployment | Directory | Module | HCP Terraform workspace(s) |
|---|---|---|---|
| Compute Engine | [`vm/`](vm/) | `hashicorp/terraform-enterprise-hvd/google` `1.1.0` | `tfe-hvd-gcp-vm` |
| GKE | [`gke/`](gke/) | `hashicorp/terraform-enterprise-gke-hvd/google` `0.1.0` | `tfe-hvd-gke-infra` -> `-addons` -> `-tfe` |

The VM path is a single apply. The GKE path is deliberately split into infrastructure, cluster addons, and TFE application states. Cloud SQL supplies PostgreSQL, Memorystore supplies Redis, GCS supplies object storage, Secret Manager holds bootstrap values, and a pre-existing delegated Cloud DNS public zone supplies DNS.

```mermaid
flowchart TD
	HCP["HCP Terraform CLI workspaces"] -->|"OIDC token"| WIF["GCP Workload Identity Federation"]
	WIF --> SA["Dedicated Terraform run service account"]
	SA --> VM["Compute Engine TFE: 10.3.0.0/16"]
	SA --> INFRA["GKE infra: 10.2.0.0/16"]
	INFRA --> ADDONS["external-dns"]
	INFRA --> TFE["TFE Helm release"]
	ADDONS --> DNS["Cloud DNS public zone"]
	VM --> DNS
	VM & TFE --> SQL["Cloud SQL"]
	VM & TFE --> REDIS["Memorystore"]
	VM & TFE --> GCS["GCS"]
	VM & TFE --> SM["Secret Manager"]
```

## Repository layout

```text
.
├── vm/             # single apply: VPC, backing services, Compute Engine TFE, DNS
├── gke/
│   ├── infra/      # VPC, GKE, backing services, Workload Identity service accounts
│   ├── addons/     # external-dns
│   └── tfe/        # Kubernetes secrets, TFE chart, LoadBalancer source ranges
└── scripts/        # one-time Secret Manager bootstrap
```

## Fresh-project preflight

Install Terraform `>= 1.9`, Google Cloud CLI, `openssl`, `jq`, `kubectl`, Helm, Git, ShellCheck, and TFLint. Authenticate locally and select the brand-new project:

```sh
gcloud auth login
gcloud auth application-default login
gcloud config set project "<PROJECT_ID>"
gcloud auth list
gcloud projects describe "<PROJECT_ID>" --format='table(projectId,projectNumber,lifecycleState)'
terraform login
```

The human/bootstrap principal needs these project roles for the one-time setup shown below:

| Role | Why |
|---|---|
| `roles/serviceusage.serviceUsageAdmin` | enable required APIs |
| `roles/iam.workloadIdentityPoolAdmin` | create the WIF pool and provider |
| `roles/iam.serviceAccountAdmin` | create the run service account and its impersonation policy |
| `roles/resourcemanager.projectIamAdmin` | grant demo deployment roles to that service account |
| `roles/secretmanager.admin` | run the secret bootstrap script |
| `roles/dns.admin` | create or inspect the delegated public zone |

An Owner can perform all of these actions, but separate roles make the required capabilities explicit.

Enable services before running any configuration:

```sh
PROJECT_ID="<PROJECT_ID>"
gcloud services enable --project "$PROJECT_ID" \
	artifactregistry.googleapis.com \
	cloudresourcemanager.googleapis.com \
	compute.googleapis.com \
	container.googleapis.com \
	dns.googleapis.com \
	iam.googleapis.com \
	iamcredentials.googleapis.com \
	iap.googleapis.com \
	logging.googleapis.com \
	monitoring.googleapis.com \
	redis.googleapis.com \
	secretmanager.googleapis.com \
	serviceusage.googleapis.com \
	servicenetworking.googleapis.com \
	sqladmin.googleapis.com \
	sts.googleapis.com \
	storage.googleapis.com

gcloud services list --project "$PROJECT_ID" --enabled \
	--format='value(config.name)' | sort
```

Create a public Cloud DNS zone once and delegate its name servers at the domain registrar. The Terraform roots consume the managed-zone resource name, not the DNS suffix.

```sh
gcloud dns managed-zones create "<ZONE_RESOURCE_NAME>" \
	--project "$PROJECT_ID" \
	--dns-name "example.com." \
	--description "Public TFE demo zone"
gcloud dns managed-zones describe "<ZONE_RESOURCE_NAME>" \
	--project "$PROJECT_ID" --format='value(nameServers)'
```

### Version, machine, and quota checks

The GKE module's built-in cluster path cannot pin Kubernetes and forces preemptible nodes. This repository instead creates a VPC-native cluster directly and passes it to module `0.1.0` as an existing cluster. Select a version currently available in the `REGULAR` channel and set it as `gke_kubernetes_version`:

```sh
REGION="australia-southeast1"
gcloud container get-server-config --region "$REGION" \
	--format='yaml(channels,validMasterVersions)'

gcloud compute machine-types describe e2-standard-8 --zone "${REGION}-a"
gcloud compute machine-types describe n2-standard-4 --zone "${REGION}-a"
gcloud compute regions describe "$REGION" --format='table(quotas.metric,quotas.limit,quotas.usage)'
gcloud sql tiers list --filter="region:$REGION OR region:\"\"" --format='table(tier,RAM,DiskQuota)'
```

The pinned module defaults verified from the Registry are `e2-standard-4` for GKE and `n2-standard-4` for Compute Engine. This repository intentionally defaults GKE to `e2-standard-8`: chart `1.6.10` requests 4 vCPU and 8 GiB for TFE, while a four-vCPU GKE node has less than 4 vCPU allocatable after system reservations. Both machine types remain configurable. Check regional CPU quota, external IP quota, persistent-disk quota, GKE cluster quota, Cloud SQL availability, Memorystore capacity, and private-service-access ranges before applying. Regional GKE with one node per zone creates three nodes, so the default requires quota for 24 E2 vCPUs.

## HCP Terraform dynamic credentials

All HCP Terraform runs authenticate through GCP Workload Identity Federation. Do not set `GOOGLE_CREDENTIALS` or `GOOGLE_APPLICATION_CREDENTIALS`; either would conflict with dynamic credentials.

Run the following Terraform locally once with your authenticated bootstrap principal. It creates a WIF pool/provider scoped to the `jaz-hashi` organization, Default Project, and exactly these four workspaces; a dedicated service account; demo-grade deployment roles; and the service-account impersonation binding. No service-account key is created by this bootstrap.

```hcl
terraform {
	required_version = ">= 1.9"
	required_providers {
		google = {
			source  = "hashicorp/google"
			version = "~> 6.6"
		}
	}
}

variable "project_id" {
	type = string
}

provider "google" {
	project = var.project_id
}

locals {
	pool_id     = "hcp-terraform"
	provider_id = "hcp-terraform"
	workspaces = [
		"tfe-hvd-gcp-vm",
		"tfe-hvd-gke-infra",
		"tfe-hvd-gke-addons",
		"tfe-hvd-gke-tfe",
	]
	run_roles = toset([
		"roles/compute.admin",
		"roles/container.admin",
		"roles/dns.admin",
		"roles/iam.serviceAccountAdmin",
		"roles/iam.serviceAccountKeyAdmin",
		"roles/iam.serviceAccountUser",
		"roles/redis.admin",
		"roles/resourcemanager.projectIamAdmin",
		"roles/secretmanager.admin",
		"roles/serviceusage.serviceUsageConsumer",
		"roles/servicenetworking.networksAdmin",
		"roles/cloudsql.admin",
		"roles/storage.admin",
	])
}

resource "google_iam_workload_identity_pool" "hcp_terraform" {
	workload_identity_pool_id = local.pool_id
	display_name              = "HCP Terraform"
}

resource "google_iam_workload_identity_pool_provider" "hcp_terraform" {
	workload_identity_pool_id          = google_iam_workload_identity_pool.hcp_terraform.workload_identity_pool_id
	workload_identity_pool_provider_id = local.provider_id
	display_name                       = "HCP Terraform"

	attribute_mapping = {
		"google.subject"                        = "assertion.sub"
		"attribute.aud"                         = "assertion.aud"
		"attribute.terraform_organization_name" = "assertion.terraform_organization_name"
		"attribute.terraform_project_name"      = "assertion.terraform_project_name"
		"attribute.terraform_workspace_name"    = "assertion.terraform_workspace_name"
		"attribute.terraform_run_phase"         = "assertion.terraform_run_phase"
	}

	attribute_condition = <<-EOT
		assertion.terraform_organization_name == "jaz-hashi" &&
		assertion.terraform_project_name == "Default Project" &&
		assertion.terraform_workspace_name in ${jsonencode(local.workspaces)} &&
		assertion.terraform_run_phase in ["plan", "apply"]
	EOT

	oidc {
		issuer_uri = "https://app.terraform.io"
	}
}

resource "google_service_account" "hcp_terraform" {
	account_id   = "hcp-terraform-tfe"
	display_name = "HCP Terraform TFE deployments"
}

resource "google_service_account_iam_member" "hcp_terraform" {
	service_account_id = google_service_account.hcp_terraform.name
	role               = "roles/iam.workloadIdentityUser"
	member             = "principalSet://iam.googleapis.com/${google_iam_workload_identity_pool.hcp_terraform.name}/*"
}

resource "google_project_iam_member" "hcp_terraform" {
	for_each = local.run_roles
	project  = var.project_id
	role     = each.value
	member   = "serviceAccount:${google_service_account.hcp_terraform.email}"
}

output "run_service_account_email" {
	value = google_service_account.hcp_terraform.email
}

output "workload_provider_name" {
	value = google_iam_workload_identity_pool_provider.hcp_terraform.name
}
```

`roles/iam.serviceAccountKeyAdmin` is included only because VM HVD module `1.1.0` unconditionally creates `google_service_account_key.tfe`. That key is an upstream module defect for a keyless design and remains in encrypted state even though the Compute Engine VM can use its attached service account. Remove this role and expect the VM apply to fail, or fork/upgrade the module after upstream makes key creation optional. This is a production blocker.

### AWS, Azure, and GCP trust comparison

| Platform | Trust scope behavior |
|---|---|
| AWS IAM | A trust policy can use wildcard subject matching, so one role can accept a family of workspace/run-phase subjects. |
| Azure Entra ID | Federated credentials require an exact subject; each workspace and run phase needs its own credential. |
| GCP WIF | Sits between them: one provider can accept many subjects, while a CEL attribute condition restricts organization, project, workspace names, and run phases. |

## Workspaces and variables

Create CLI-driven workspaces with no VCS connection in the `jaz-hashi` organization and Default Project:

- `tfe-hvd-gcp-vm`: Compute Engine single apply.
- `tfe-hvd-gke-infra`: GKE, VPC, Cloud SQL, Memorystore, GCS, and service accounts.
- `tfe-hvd-gke-addons`: external-dns.
- `tfe-hvd-gke-tfe`: Kubernetes secrets and TFE Helm chart.

Create a variable set named `gcp-tfe-oidc-dynamic-credentials`, attach it to all four workspaces, and add these environment variables:

| Key | Value |
|---|---|
| `TFC_GCP_PROVIDER_AUTH` | `true` |
| `TFC_GCP_RUN_SERVICE_ACCOUNT_EMAIL` | `REPLACE_WITH_RUN_SERVICE_ACCOUNT_EMAIL` |
| `TFC_GCP_WORKLOAD_PROVIDER_NAME` | `REPLACE_WITH_WORKLOAD_PROVIDER_NAME` |

Replace the last two values with the bootstrap outputs. The canonical provider name has the form `projects/<number>/locations/global/workloadIdentityPools/<pool>/providers/<provider>`.

Set deployment variables:

| Workspace | Required Terraform variables |
|---|---|
| `tfe-hvd-gcp-vm` | `project_id`, `friendly_name_prefix`, `tfe_fqdn`, `dns_zone_name`, `allowed_ingress_cidrs`; region/machine/image optional |
| `tfe-hvd-gke-infra` | `project_id`, `friendly_name_prefix`, `tfe_fqdn`, `dns_zone_name`, `gke_kubernetes_version`, `allowed_ingress_cidrs`; region/machine/control-plane CIDRs optional |
| `tfe-hvd-gke-addons` | none; reads infra remote state |
| `tfe-hvd-gke-tfe` | `tfe_image_tag` optional |

Manually enable remote state sharing on `tfe-hvd-gke-infra`: **Settings -> General -> Remote State Sharing**, then share with `tfe-hvd-gke-addons` and `tfe-hvd-gke-tfe`. The available API tooling cannot set this control.

Hosted HCP Terraform runner egress addresses are not a stable allowlist. Leave `gke_control_plane_authorized_cidrs=[]` only for hosted execution; it leaves the public endpoint protected by GKE authentication but not source CIDRs. For a restricted endpoint, run an HCP Terraform Agent with network reachability and supply only agent/operator CIDRs.

## Bootstrap secrets

Create the six shared secrets once:

```sh
export GCP_PROJECT_ID="<PROJECT_ID>"
export TFE_HOSTED_ZONE="example.com"
export TFE_LICENSE_PATH="/path/to/terraform.hclic"

# Optional trusted TLS inputs; set all three or none.
export TLS_CERT_PATH="/path/to/wildcard-cert.pem"
export TLS_KEY_PATH="/path/to/wildcard-key.pem"
export TLS_CA_BUNDLE_PATH="/path/to/ca-bundle.pem"

./scripts/create_tfe_secrets.sh
```

See [`scripts/README.md`](scripts/README.md). Omitting TLS paths generates sandbox-only self-signed TLS. The script never writes secret values to command arguments and does not replace existing values unless `--rotate` is confirmed.

## Deploy and destroy

```sh
# Compute Engine: one apply
cd vm && terraform init && terraform apply

# GKE: apply in order
cd gke/infra  && terraform init && terraform apply
cd ../addons  && terraform init && terraform apply
cd ../tfe     && terraform init && terraform apply
```

Destroy GKE in reverse order (`tfe`, `addons`, `infra`). The VM deployment is independent. Downstream state reads use `try()` plus count gating so destroy plans remain evaluable if infra outputs are absent, though in-cluster objects cannot be deleted after the cluster itself is gone.

## Security and production readiness

This repository is not production ready:

- Both TFE deployments use public load balancers. CIDR allowlists are required but do not replace private connectivity, Cloud Armor/WAF design, or enterprise ingress controls.
- Hosted HCP Terraform requires a publicly reachable GKE control-plane endpoint in this design. Use a private agent and private endpoint for production.
- TFE runs one replica. There is no proven failover, cross-region DR, restore automation, or declared RTO/RPO.
- TFE secrets are read into encrypted HCP Terraform state and Kubernetes Secrets. Restrict state access and Kubernetes RBAC; consider Secret Manager CSI or an external secrets operator.
- The GKE infra state includes generated Cloud SQL and Memorystore credentials. The TFE layer state includes the license, encryption/database passwords, Redis auth string, and TLS private key.
- VM module `1.1.0` unconditionally creates a service-account key. This violates the intended fully keyless posture and is a production blocker until the module is fixed or replaced.
- Module `0.1.0` is old. This repository avoids its unpinned/preemptible cluster path, but its backing-service implementation and Google provider v5 constraint still need review before production.
- Cloud DNS grants `roles/dns.admin` at project scope because Cloud DNS managed zones do not expose zone-level IAM policy resources. Put DNS in a dedicated project to narrow blast radius.
- external-dns uses `policy=sync`, so compromised DNS permissions or a bad Service annotation can delete managed records. Its TXT owner ID and domain filter reduce collisions but are not authorization boundaries.
- Monitoring, alerting, budgets, Network Policy, Binary Authorization, customer-managed encryption keys, certificate rotation, and tested backup restores are not implemented.
- The HVD modules are community software without a support SLA. Recheck module, provider, chart, TFE image, GKE version, quotas, and costs before every deployment.