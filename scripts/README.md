# TFE Secrets Setup

`create_tfe_secrets.sh` is a one-time setup script that generates a self-signed CA and wildcard TLS certificate for your DNS zone, then creates the GCP Secret Manager secrets required by the TFE HVD module. A single wildcard cert covers every TFE subdomain under the zone (e.g. `tfe-vm.<zone>`).

## GCP vs AWS naming

Unlike AWS Secrets Manager, **GCP Secret Manager names cannot contain `/`**. Secrets are therefore named with hyphens: `<prefix>-<suffix>` (e.g. `tfe-demo-license`), **not** `<prefix>/<suffix>` as in the AWS companion repository. Keep `SECRET_PREFIX` here in sync with the `secret_prefix` Terraform variable in `vm/` — the module constructs secret IDs as `"${secret_prefix}-${suffix}"`.

## What gets created

| Secret (`<prefix>-…`) | Format | Contents | Base64? |
|---|---|---|---|
| `<prefix>-license` | Plaintext | Raw `.hclic` file contents | No |
| `<prefix>-encryption-password` | Plaintext | Random 32-char alphanumeric password | No |
| `<prefix>-database-password` | Plaintext | Random 24-char mixed-complexity password | No |
| `<prefix>-redis-password` | Plaintext | Random 24-char mixed-complexity password | No |
| `<prefix>-tls-cert` | Plaintext (base64) | Self-signed wildcard TLS certificate (PEM) | **Yes** |
| `<prefix>-tls-privkey` | Plaintext (base64) | TLS private key (PEM) | **Yes** |
| `<prefix>-tls-ca-bundle` | Plaintext (base64) | Self-signed CA certificate (PEM) | **Yes** |

The three TLS secrets are base64-encoded because the HVD module (`hashicorp/terraform-enterprise-hvd/google`) documents that it expects base64-encoded PEM strings for `tfe_tls_cert_secret_id`, `tfe_tls_privkey_secret_id`, and `tfe_tls_ca_bundle_secret_id`. The license, passwords, and Redis password are stored as plain text.

> ⚠️ **`--rotate`:** Secrets that already exist are **skipped** by default (idempotent re-runs are safe). Pass `--rotate` to add a new secret version with freshly generated values. **Do not use `--rotate` against a live TFE deployment** — rotating the encryption and database passwords without a coordinated `terraform apply` will break TFE.

## Prerequisites

- `gcloud` CLI, authenticated with an account that has `roles/secretmanager.admin` (or equivalent) on the target project
- `openssl`
- The `secretmanager.googleapis.com` API enabled in the project

## Required environment variables

| Variable | Description |
|---|---|
| `TFE_DNS_ZONE` | DNS zone the wildcard TLS cert covers (e.g. `example.com`). The cert is issued for `*.<zone>` and `<zone>`, serving every TFE subdomain. |
| `GCP_PROJECT_ID` | GCP project ID to create the secrets in. |
| `SECRET_PREFIX` | Prefix for all secret names — **no slashes** (e.g. `tfe-demo`). Must match the Terraform `secret_prefix` variable. |
| `TFE_LICENSE_PATH` | Local path to your TFE license file (`.hclic`). |

## Usage

```bash
export TFE_DNS_ZONE="example.com"
export GCP_PROJECT_ID="my-gcp-project"
export SECRET_PREFIX="tfe-demo"
export TFE_LICENSE_PATH="/path/to/terraform.hclic"

./scripts/create_tfe_secrets.sh

# To add new versions of all secrets (e.g. before a fresh demo deployment):
./scripts/create_tfe_secrets.sh --rotate
```

Secret names are printed as they are created or skipped. You do **not** need to copy any resource paths into Terraform variables — both the `vm/` config resolves secrets by name via `"${secret_prefix}-${suffix}"` (e.g. `"tfe-demo-license"`). Keep `SECRET_PREFIX` and the Terraform `secret_prefix` variable in sync.
