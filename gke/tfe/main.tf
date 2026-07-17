locals {
  tfe_namespace       = "tfe"
  tfe_service_account = "tfe"
  tfe_registry        = "images.releases.hashicorp.com"

  tfe_license             = local.infra_exists ? data.google_secret_manager_secret_version.tfe["license"].secret_data : ""
  tfe_encryption_password = local.infra_exists ? data.google_secret_manager_secret_version.tfe["encryption_password"].secret_data : ""
  tfe_database_password   = local.infra_exists ? data.google_secret_manager_secret_version.tfe["database_password"].secret_data : ""
  tfe_tls_cert_pem        = local.infra_exists ? base64decode(data.google_secret_manager_secret_version.tfe["tls_cert"].secret_data) : ""
  tfe_tls_key_pem         = local.infra_exists ? base64decode(data.google_secret_manager_secret_version.tfe["tls_privkey"].secret_data) : ""
  tfe_ca_bundle_pem       = local.infra_exists ? base64decode(data.google_secret_manager_secret_version.tfe["tls_ca_bundle"].secret_data) : ""
  redis_ca_bundle_pem     = local.infra_exists ? join("\n", [for certificate in local.infra.tfe_redis_server_ca_certs : certificate.cert]) : ""
  combined_ca_bundle_b64  = base64encode(join("\n", compact([local.tfe_ca_bundle_pem, local.redis_ca_bundle_pem])))
}

resource "kubernetes_namespace_v1" "tfe" {
  count = local.infra_exists ? 1 : 0

  metadata {
    name = local.tfe_namespace
  }
}

resource "kubernetes_secret_v1" "image_pull" {
  count = local.infra_exists ? 1 : 0

  metadata {
    name      = "terraform-enterprise"
    namespace = kubernetes_namespace_v1.tfe[0].metadata[0].name
  }

  type = "kubernetes.io/dockerconfigjson"

  data = {
    ".dockerconfigjson" = jsonencode({
      auths = {
        (local.tfe_registry) = {
          username = "terraform"
          password = local.tfe_license
          auth     = base64encode("terraform:${local.tfe_license}")
        }
      }
    })
  }
}

resource "kubernetes_secret_v1" "tfe" {
  count = local.infra_exists ? 1 : 0

  metadata {
    name      = "tfe-secrets"
    namespace = kubernetes_namespace_v1.tfe[0].metadata[0].name
  }

  data = {
    TFE_LICENSE             = local.tfe_license
    TFE_ENCRYPTION_PASSWORD = local.tfe_encryption_password
    TFE_DATABASE_PASSWORD   = local.tfe_database_password
    TFE_REDIS_PASSWORD      = local.infra.tfe_redis_password
  }
}

resource "kubernetes_secret_v1" "tls" {
  count = local.infra_exists ? 1 : 0

  metadata {
    name      = "tfe-certificates"
    namespace = kubernetes_namespace_v1.tfe[0].metadata[0].name
  }

  type = "kubernetes.io/tls"

  data = {
    "tls.crt" = local.tfe_tls_cert_pem
    "tls.key" = local.tfe_tls_key_pem
  }
}

resource "helm_release" "terraform_enterprise" {
  count = local.infra_exists ? 1 : 0

  name       = "terraform-enterprise"
  repository = "https://helm.releases.hashicorp.com"
  chart      = "terraform-enterprise"
  version    = "1.6.10"
  namespace  = kubernetes_namespace_v1.tfe[0].metadata[0].name

  wait    = true
  timeout = 1800

  values = [yamlencode({
    replicaCount = 1

    tls = {
      certificateSecret = kubernetes_secret_v1.tls[0].metadata[0].name
      caCertData        = local.combined_ca_bundle_b64
    }

    image = {
      repository = local.tfe_registry
      name       = "hashicorp/terraform-enterprise"
      tag        = var.tfe_image_tag
    }

    imagePullSecrets = [{ name = kubernetes_secret_v1.image_pull[0].metadata[0].name }]

    serviceAccount = {
      enabled = true
      name    = local.tfe_service_account
      annotations = {
        "iam.gke.io/gcp-service-account" = local.infra.tfe_service_account_email
      }
    }

    agents = {
      rbac = {
        enabled = true
      }
    }

    # The public entry point is the separate Terraform-owned LoadBalancer
    # Service below; chart 1.6.10 cannot render loadBalancerSourceRanges.
    service = {
      type = "ClusterIP"
      port = 443
    }

    env = {
      secretRefs = [{ name = kubernetes_secret_v1.tfe[0].metadata[0].name }]

      variables = {
        TFE_HOSTNAME = local.infra.tfe_fqdn

        TFE_DATABASE_HOST       = local.infra.tfe_database_host
        TFE_DATABASE_NAME       = local.infra.tfe_database_name
        TFE_DATABASE_USER       = local.infra.tfe_database_user
        TFE_DATABASE_PARAMETERS = "sslmode=require"

        TFE_OBJECT_STORAGE_TYPE           = "google"
        TFE_OBJECT_STORAGE_GOOGLE_BUCKET  = local.infra.tfe_gcs_bucket
        TFE_OBJECT_STORAGE_GOOGLE_PROJECT = local.infra.project_id

        TFE_REDIS_HOST     = local.infra.tfe_redis_host
        TFE_REDIS_USE_AUTH = "true"
        TFE_REDIS_USE_TLS  = "true"
      }
    }
  })]
}

# Chart 1.6.10 does not render loadBalancerSourceRanges, and
# kubernetes_manifest cannot adopt a Helm-owned Service, so the chart Service
# stays ClusterIP and Terraform owns the public LoadBalancer Service. Chart
# pods carry the selector label app=terraform-enterprise and serve HTTPS on
# tfe.privateHttpsPort 8443.
resource "kubernetes_service_v1" "tfe_load_balancer" {
  count = local.infra_exists ? 1 : 0

  metadata {
    name      = "terraform-enterprise-lb"
    namespace = kubernetes_namespace_v1.tfe[0].metadata[0].name

    annotations = {
      "external-dns.alpha.kubernetes.io/hostname" = local.infra.tfe_fqdn
    }
  }

  spec {
    type                        = "LoadBalancer"
    load_balancer_ip            = local.infra.tfe_load_balancer_ip
    load_balancer_source_ranges = local.infra.allowed_ingress_cidrs

    selector = {
      app = "terraform-enterprise"
    }

    port {
      name        = "https"
      port        = 443
      target_port = 8443
      protocol    = "TCP"
    }
  }

  depends_on = [helm_release.terraform_enterprise]
}