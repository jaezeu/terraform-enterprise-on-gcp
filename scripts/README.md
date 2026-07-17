# TFE secret bootstrap

`create_tfe_secrets.sh` creates these Secret Manager secrets in `GCP_PROJECT_ID`:

| Secret | Content |
|---|---|
| `tfe-license` | raw `.hclic` license |
| `tfe-encryption-password` | generated password |
| `tfe-database-password` | generated Cloud SQL password |
| `tfe-tls-cert` | base64-encoded PEM certificate |
| `tfe-tls-privkey` | base64-encoded unencrypted PEM key |
| `tfe-tls-ca-bundle` | base64-encoded PEM CA bundle |

Prerequisites are authenticated `gcloud`, `openssl`, and permission to create secrets and secret versions. Required environment variables are `GCP_PROJECT_ID`, `TFE_HOSTED_ZONE`, and `TFE_LICENSE_PATH`. Set `TLS_CERT_PATH`, `TLS_KEY_PATH`, and `TLS_CA_BUNDLE_PATH` together for trusted TLS; if all are omitted, the script creates sandbox-only self-signed TLS.

```sh
export GCP_PROJECT_ID="<project-id>"
export TFE_HOSTED_ZONE="example.com"
export TFE_LICENSE_PATH="/path/to/terraform.hclic"
./scripts/create_tfe_secrets.sh
```

Existing secrets are skipped. `--rotate` adds new versions only after an interactive confirmation. Never rotate the encryption or database password independently of the running TFE deployment and Cloud SQL user; doing so can make TFE unavailable.

Secret values pass to `gcloud` over stdin, not command arguments. Terraform still reads them into encrypted HCP Terraform state when building the VM or Kubernetes Secrets, so restrict workspace state access.