resource "kubernetes_namespace_v1" "external_dns" {
  count = local.infra_exists ? 1 : 0

  metadata {
    name = "external-dns"
  }
}

resource "helm_release" "external_dns" {
  count = local.infra_exists ? 1 : 0

  name       = "external-dns"
  repository = "https://kubernetes-sigs.github.io/external-dns/"
  chart      = "external-dns"
  version    = "1.21.1"
  namespace  = kubernetes_namespace_v1.external_dns[0].metadata[0].name

  wait    = true
  timeout = 600

  values = [yamlencode({
    provider = {
      name = "google"
    }
    serviceAccount = {
      create = true
      name   = "external-dns"
      annotations = {
        "iam.gke.io/gcp-service-account" = local.infra.external_dns_service_account_email
      }
    }
    extraArgs = ["--google-project=${local.infra.project_id}"]

    sources       = ["service"]
    policy        = "sync"
    txtOwnerId    = local.infra.gke_cluster_name
    domainFilters = [local.infra.dns_zone_name]
  })]
}