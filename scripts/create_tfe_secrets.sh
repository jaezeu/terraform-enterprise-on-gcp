#!/usr/bin/env bash

set -euo pipefail

log() { echo "[INFO]  $*" >&2; }
warn() { echo "[WARN]  $*" >&2; }
die() { echo "[ERROR] $*" >&2; exit 1; }

require() {
  for command_name in "$@"; do
    command -v "$command_name" &>/dev/null || die "'$command_name' not found; install it first."
  done
}

set_secret() {
  local secret_name="$1"
  local secret_value="$2"

  if gcloud secrets describe "$secret_name" --project "$GCP_PROJECT_ID" --quiet &>/dev/null; then
    if [[ "$ROTATE" != "true" ]]; then
      log "Secret '$secret_name' already exists; skipping (pass --rotate to add a version)."
      return 0
    fi
    log "Adding a new version to '$secret_name'."
  else
    log "Creating secret '$secret_name'."
    gcloud secrets create "$secret_name" \
      --project "$GCP_PROJECT_ID" \
      --replication-policy automatic \
      --quiet
  fi

  printf '%s' "$secret_value" | gcloud secrets versions add "$secret_name" \
    --project "$GCP_PROJECT_ID" \
    --data-file=- \
    --quiet
}

ROTATE=false
for argument in "$@"; do
  case "$argument" in
    --rotate) ROTATE=true ;;
    *) die "Unknown argument: '$argument' (usage: $0 [--rotate])" ;;
  esac
done

if [[ "$ROTATE" == "true" ]]; then
  warn "Existing secrets will receive new versions."
  warn "Rotating encryption or database passwords without coordinating TFE will break it."
  read -r -p "Type 'rotate' to continue: " confirmation
  [[ "$confirmation" == "rotate" ]] || die "Aborted."
fi

require gcloud openssl base64

[[ -n "${GCP_PROJECT_ID:-}" ]] || die "GCP_PROJECT_ID is not set."
[[ -n "${TFE_HOSTED_ZONE:-}" ]] || die "TFE_HOSTED_ZONE is not set."
[[ -n "${TFE_LICENSE_PATH:-}" ]] || die "TFE_LICENSE_PATH is not set."
[[ -f "$TFE_LICENSE_PATH" ]] || die "TFE license file not found: $TFE_LICENSE_PATH"

if ! gcloud projects describe "$GCP_PROJECT_ID" --quiet &>/dev/null; then
  die "Cannot access GCP project '$GCP_PROJECT_ID'. Check gcloud auth and permissions."
fi

if [[ ! "$TFE_HOSTED_ZONE" =~ ^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?)+$ ]]; then
  die "TFE_HOSTED_ZONE must be a DNS zone without a scheme, wildcard, path, or trailing dot."
fi

tls_input_count=0
for tls_variable in TLS_CERT_PATH TLS_KEY_PATH TLS_CA_BUNDLE_PATH; do
  [[ -n "${!tls_variable:-}" ]] && tls_input_count=$((tls_input_count + 1))
done
[[ "$tls_input_count" -eq 0 || "$tls_input_count" -eq 3 ]] || \
  die "Set TLS_CERT_PATH, TLS_KEY_PATH, and TLS_CA_BUNDLE_PATH together, or leave all three unset."

temporary_directory="$(mktemp -d)"
trap 'rm -rf "$temporary_directory"' EXIT

ca_key="$temporary_directory/ca.key"
ca_certificate="$temporary_directory/ca.crt"
tls_key="$temporary_directory/tfe.key"
tls_request="$temporary_directory/tfe.csr"
tls_certificate="$temporary_directory/tfe.crt"
tls_extensions="$temporary_directory/tfe.ext"
wildcard_domain="*.${TFE_HOSTED_ZONE}"

if [[ "$tls_input_count" -eq 3 ]]; then
  for tls_file in "$TLS_CERT_PATH" "$TLS_KEY_PATH" "$TLS_CA_BUNDLE_PATH"; do
    [[ -f "$tls_file" ]] || die "TLS input file not found: $tls_file"
  done

  cp "$TLS_CERT_PATH" "$tls_certificate"
  cp "$TLS_KEY_PATH" "$tls_key"
  cp "$TLS_CA_BUNDLE_PATH" "$ca_certificate"

  openssl x509 -in "$tls_certificate" -noout >/dev/null 2>&1 || die "TLS_CERT_PATH is not a PEM certificate."
  openssl pkey -in "$tls_key" -passin pass: -noout >/dev/null 2>&1 || die "TLS_KEY_PATH is not an unencrypted PEM private key."
  openssl verify -CAfile "$ca_certificate" "$tls_certificate" >/dev/null 2>&1 || die "TLS_CA_BUNDLE_PATH does not verify TLS_CERT_PATH."
  openssl x509 -in "$tls_certificate" -noout -checkhost "tfe-check.${TFE_HOSTED_ZONE}" >/dev/null 2>&1 || \
    die "TLS_CERT_PATH must cover *.${TFE_HOSTED_ZONE}."
  openssl x509 -in "$tls_certificate" -pubkey -noout > "$temporary_directory/cert.pub"
  openssl pkey -in "$tls_key" -passin pass: -pubout > "$temporary_directory/key.pub" 2>/dev/null
  cmp -s "$temporary_directory/cert.pub" "$temporary_directory/key.pub" || die "TLS key does not match the certificate."
else
  warn "Generating sandbox-only self-signed TLS. Clients must trust the generated CA manually."
  openssl genrsa -out "$ca_key" 4096 2>/dev/null
  openssl req -x509 -new -nodes -key "$ca_key" -sha256 -days 3650 \
    -subj "/C=AU/O=HashiCorp Sandbox/CN=TFE Sandbox CA" \
    -out "$ca_certificate" 2>/dev/null
  openssl genrsa -out "$tls_key" 4096 2>/dev/null
  openssl req -new -key "$tls_key" \
    -subj "/C=AU/O=HashiCorp Sandbox/CN=${wildcard_domain}" \
    -out "$tls_request" 2>/dev/null

  cat > "$tls_extensions" <<EOF
authorityKeyIdentifier=keyid,issuer
basicConstraints=CA:FALSE
keyUsage=digitalSignature,nonRepudiation,keyEncipherment,dataEncipherment
subjectAltName=@alt_names

[alt_names]
DNS.1=${wildcard_domain}
DNS.2=${TFE_HOSTED_ZONE}
EOF

  openssl x509 -req -in "$tls_request" -CA "$ca_certificate" -CAkey "$ca_key" \
    -CAcreateserial -out "$tls_certificate" -days 825 -sha256 \
    -extfile "$tls_extensions" 2>/dev/null
  openssl verify -CAfile "$ca_certificate" "$tls_certificate" >/dev/null
fi

tfe_license="$(cat "$TFE_LICENSE_PATH")"
encryption_password="$(openssl rand -hex 24)Aa1!"
database_password="$(openssl rand -hex 24)Aa1!"
tls_certificate_base64="$(base64 < "$tls_certificate" | tr -d '\n')"
tls_key_base64="$(base64 < "$tls_key" | tr -d '\n')"
ca_bundle_base64="$(base64 < "$ca_certificate" | tr -d '\n')"

set_secret "tfe-license" "$tfe_license"
set_secret "tfe-encryption-password" "$encryption_password"
set_secret "tfe-database-password" "$database_password"
set_secret "tfe-tls-cert" "$tls_certificate_base64"
set_secret "tfe-tls-privkey" "$tls_key_base64"
set_secret "tfe-tls-ca-bundle" "$ca_bundle_base64"

log "All six TFE secrets are present in project '$GCP_PROJECT_ID'."