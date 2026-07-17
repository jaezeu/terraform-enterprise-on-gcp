#!/usr/bin/env bash
# =============================================================================
# create_tfe_secrets.sh
# Creates the GCP Secret Manager secrets required by the TFE HVD modules.
# Generates a self-signed CA + wildcard TLS certificate for the DNS zone so a
# single cert serves every TFE subdomain under it (e.g. tfe-vm.<zone>).
#
# GCP SECRET MANAGER NAMING NOTE:
#   Unlike AWS Secrets Manager, GCP Secret Manager secret names cannot contain
#   '/'. Secrets are therefore named with hyphens: '<prefix>-<suffix>'
#   (e.g. 'tfe-demo-license'), NOT '<prefix>/<suffix>'.
#   Keep SECRET_PREFIX and the Terraform secret_prefix variable in sync.
#
# Secrets that already exist are left untouched by default (idempotent).
# Pass --rotate to add a new secret version — do NOT do this against a live
# TFE deployment: it rotates the encryption and database passwords without
# updating the running instance, which will break TFE.
#
# Prerequisites:
#   - gcloud CLI (authenticated and with Secret Manager write access)
#   - openssl
#
# Required environment variables:
#   TFE_DNS_ZONE        Cloud DNS zone name the cert covers (e.g. 'example.com')
#   GCP_PROJECT_ID      GCP project ID to create secrets in
#   SECRET_PREFIX       e.g. 'tfe-demo' (no slashes allowed)
#   TFE_LICENSE_PATH    path to your .hclic file
#
# Usage:
#   ./scripts/create_tfe_secrets.sh [--rotate]
# =============================================================================

set -euo pipefail

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------
log() { echo "[INFO]  $*" >&2; }
die() { echo "[ERROR] $*" >&2; exit 1; }

require() {
  for cmd in "$@"; do
    command -v "$cmd" &>/dev/null || die "'$cmd' not found — please install it first."
  done
}

generate_mixed_password() {
  local length="$1"
  local special_chars='!#%^&*_-'
  local candidate
  local special_index

  while true; do
    candidate="$(openssl rand -base64 64 | tr -dc 'A-Za-z0-9' | cut -c1-$((length - 1)))"
    [[ ${#candidate} -eq $((length - 1)) ]] || continue
    [[ "$candidate" =~ [A-Z] ]] || continue
    [[ "$candidate" =~ [a-z] ]] || continue
    [[ "$candidate" =~ [0-9] ]] || continue
    special_index=$((RANDOM % ${#special_chars}))
    printf '%s%s' "$candidate" "${special_chars:special_index:1}"
    return
  done
}
# Creates or updates (adds new version) a GCP Secret Manager secret.
# $1 = secret name (without project prefix), $2 = description, $3 = value file
create_or_update_secret() {
  local name="$1"
  local description="$2"
  local value_file="$3"

  if gcloud secrets describe "$name" --project="$GCP_PROJECT_ID" \
       --quiet &>/dev/null 2>&1; then
    if [[ "$ROTATE" == "true" ]]; then
      log "Secret '$name' already exists — adding new version (--rotate)."
      gcloud secrets versions add "$name" \
        --project="$GCP_PROJECT_ID" \
        --data-file="$value_file" \
        --quiet
    else
      log "Secret '$name' already exists — skipping (pass --rotate to overwrite)."
    fi
  else
    log "Creating secret '$name'."
    gcloud secrets create "$name" \
      --project="$GCP_PROJECT_ID" \
      --replication-policy=automatic \
      --labels="managed-by=tfe-demo-script" \
      --data-file="$value_file" \
      --quiet
    # Add description as an annotation (labels have character restrictions)
    gcloud secrets update "$name" \
      --project="$GCP_PROJECT_ID" \
      --update-labels="description=$(echo "$description" | tr '[:upper:]' '[:lower:]' | tr -cs 'a-z0-9' '-' | cut -c1-63)" \
      --quiet || true # non-fatal if label update fails
  fi
}

# ---------------------------------------------------------------------------
# Argument parsing
# ---------------------------------------------------------------------------
ROTATE=false
for arg in "$@"; do
  case "$arg" in
    --rotate) ROTATE=true ;;
    *) die "Unknown argument: '$arg' (usage: $0 [--rotate])" ;;
  esac
done

if [[ "$ROTATE" == "true" ]]; then
  log "--rotate: existing secrets WILL get a new version with fresh values."
  log "Do NOT do this against a live TFE deployment — rotating the encryption"
  log "and database passwords without updating TFE/Cloud SQL will break it."
  read -r -p "Type 'rotate' to continue: " confirm
  [[ "$confirm" == "rotate" ]] || die "Aborted."
fi

# ---------------------------------------------------------------------------
# Preflight: tools and required env vars
# ---------------------------------------------------------------------------
require gcloud openssl

[[ -z "${TFE_DNS_ZONE:-}"     ]] && die "TFE_DNS_ZONE is not set (e.g. example.com)."
[[ -z "${GCP_PROJECT_ID:-}"   ]] && die "GCP_PROJECT_ID is not set."
[[ -z "${SECRET_PREFIX:-}"    ]] && die "SECRET_PREFIX is not set (e.g. tfe-demo)."
[[ -z "${TFE_LICENSE_PATH:-}" ]] && die "TFE_LICENSE_PATH is not set."
[[ -f "$TFE_LICENSE_PATH"     ]] || die "TFE_LICENSE_PATH file not found: $TFE_LICENSE_PATH"

# Validate that SECRET_PREFIX contains no '/' (GCP naming constraint)
if [[ "$SECRET_PREFIX" == */* ]]; then
  die "SECRET_PREFIX '$SECRET_PREFIX' contains a '/'. GCP Secret Manager names cannot contain '/'. Use hyphens (e.g. 'tfe-demo')."
fi

# ---------------------------------------------------------------------------
# Temp directory (cleaned up on exit)
# ---------------------------------------------------------------------------
WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

WILDCARD_DOMAIN="*.${TFE_DNS_ZONE}"

log "DNS zone:       $TFE_DNS_ZONE"
log "Cert domains:   $WILDCARD_DOMAIN, $TFE_DNS_ZONE"
log "GCP project:    $GCP_PROJECT_ID"
log "Secret prefix:  $SECRET_PREFIX"
log "License file:   $TFE_LICENSE_PATH"
echo

# ---------------------------------------------------------------------------
# Generate passwords
# ---------------------------------------------------------------------------
# Encryption password: alphanumeric only (simplest — avoids quoting edge cases)
ENCRYPTION_PASSWORD="$(openssl rand -base64 48 | tr -dc 'A-Za-z0-9' | cut -c1-32)"
log "Generated encryption password (32 chars)."

# DB password: must contain uppercase, lowercase, and digit/special per Cloud SQL rules
DB_PASSWORD="$(generate_mixed_password 24)"
log "Generated database password (24 chars, mixed complexity)."

# Redis auth token: same character class restrictions as db password
REDIS_PASSWORD="$(generate_mixed_password 24)"
log "Generated Redis password (24 chars)."

# ---------------------------------------------------------------------------
# Self-signed CA + wildcard TLS certificate
# ---------------------------------------------------------------------------
CA_KEY="$WORK_DIR/ca.key"
CA_CERT="$WORK_DIR/ca.crt"
TLS_KEY="$WORK_DIR/tfe.key"
TLS_CSR="$WORK_DIR/tfe.csr"
TLS_CERT="$WORK_DIR/tfe.crt"
EXT_FILE="$WORK_DIR/tfe.ext"

log "Generating self-signed CA..."
openssl genrsa -out "$CA_KEY" 4096 2>/dev/null
openssl req -x509 -new -nodes \
  -key "$CA_KEY" \
  -sha256 -days 3650 \
  -subj "/C=US/O=HashiCorp Demo/CN=TFE Demo CA" \
  -out "$CA_CERT" 2>/dev/null

log "Generating TLS private key and CSR for $WILDCARD_DOMAIN..."
openssl genrsa -out "$TLS_KEY" 4096 2>/dev/null
openssl req -new \
  -key "$TLS_KEY" \
  -subj "/C=US/O=HashiCorp Demo/CN=${WILDCARD_DOMAIN}" \
  -out "$TLS_CSR" 2>/dev/null

# SAN covers wildcard (any single-label subdomain) plus the bare apex
cat > "$EXT_FILE" <<EOF
authorityKeyIdentifier=keyid,issuer
basicConstraints=CA:FALSE
keyUsage = digitalSignature, nonRepudiation, keyEncipherment, dataEncipherment
subjectAltName = @alt_names

[alt_names]
DNS.1 = ${WILDCARD_DOMAIN}
DNS.2 = ${TFE_DNS_ZONE}
EOF

log "Signing TLS cert with demo CA (825-day validity)..."
openssl x509 -req \
  -in "$TLS_CSR" \
  -CA "$CA_CERT" \
  -CAkey "$CA_KEY" \
  -CAcreateserial \
  -out "$TLS_CERT" \
  -days 825 \
  -sha256 \
  -extfile "$EXT_FILE" 2>/dev/null

log "Verifying certificate chain..."
openssl verify -CAfile "$CA_CERT" "$TLS_CERT" >/dev/null

# ---------------------------------------------------------------------------
# Base64-encode TLS PEM files (single line, no line wrapping)
# The TFE HVD module for GCE expects these three secrets as base64-encoded
# strings so they can be safely stored and retrieved as Secret Manager values.
# The license, encryption password, database password, and Redis password are
# stored as plain text (no base64 encoding).
# ---------------------------------------------------------------------------
TLS_CERT_B64="$(base64 < "$TLS_CERT" | tr -d '\n')"
TLS_KEY_B64="$(base64 < "$TLS_KEY"   | tr -d '\n')"
CA_BUNDLE_B64="$(base64 < "$CA_CERT" | tr -d '\n')"

# ---------------------------------------------------------------------------
# Write values to temp files for safe gcloud --data-file handling
# ---------------------------------------------------------------------------
printf '%s' "$(cat "$TFE_LICENSE_PATH")" > "$WORK_DIR/secret-license"
printf '%s' "$ENCRYPTION_PASSWORD"       > "$WORK_DIR/secret-enc-pw"
printf '%s' "$DB_PASSWORD"               > "$WORK_DIR/secret-db-pw"
printf '%s' "$REDIS_PASSWORD"            > "$WORK_DIR/secret-redis-pw"
printf '%s' "$TLS_CERT_B64"              > "$WORK_DIR/secret-tls-cert"
printf '%s' "$TLS_KEY_B64"               > "$WORK_DIR/secret-tls-key"
printf '%s' "$CA_BUNDLE_B64"             > "$WORK_DIR/secret-ca-bundle"

# ---------------------------------------------------------------------------
# Push to GCP Secret Manager
# Secret names: <prefix>-<suffix>  (NO slashes — GCP naming constraint)
# ---------------------------------------------------------------------------
echo
log "=== Creating / updating Secret Manager secrets in project: $GCP_PROJECT_ID ==="
echo

create_or_update_secret \
  "${SECRET_PREFIX}-license" \
  "TFE license (.hclic contents, plaintext)" \
  "$WORK_DIR/secret-license"
log "Created/updated: ${SECRET_PREFIX}-license"

create_or_update_secret \
  "${SECRET_PREFIX}-encryption-password" \
  "TFE encryption password (plaintext)" \
  "$WORK_DIR/secret-enc-pw"
log "Created/updated: ${SECRET_PREFIX}-encryption-password"

create_or_update_secret \
  "${SECRET_PREFIX}-database-password" \
  "TFE Cloud SQL database password (plaintext)" \
  "$WORK_DIR/secret-db-pw"
log "Created/updated: ${SECRET_PREFIX}-database-password"

create_or_update_secret \
  "${SECRET_PREFIX}-redis-password" \
  "TFE Memorystore Redis password (plaintext)" \
  "$WORK_DIR/secret-redis-pw"
log "Created/updated: ${SECRET_PREFIX}-redis-password"

create_or_update_secret \
  "${SECRET_PREFIX}-tls-cert" \
  "TFE TLS certificate (base64-encoded PEM)" \
  "$WORK_DIR/secret-tls-cert"
log "Created/updated: ${SECRET_PREFIX}-tls-cert"

create_or_update_secret \
  "${SECRET_PREFIX}-tls-privkey" \
  "TFE TLS private key (base64-encoded PEM)" \
  "$WORK_DIR/secret-tls-key"
log "Created/updated: ${SECRET_PREFIX}-tls-privkey"

create_or_update_secret \
  "${SECRET_PREFIX}-tls-ca-bundle" \
  "TFE TLS CA bundle (base64-encoded PEM)" \
  "$WORK_DIR/secret-ca-bundle"
log "Created/updated: ${SECRET_PREFIX}-tls-ca-bundle"

echo
log "Done. All secrets are in project '${GCP_PROJECT_ID}' with prefix '${SECRET_PREFIX}-'."
log "The Terraform secret_prefix variable should be set to: ${SECRET_PREFIX}"
