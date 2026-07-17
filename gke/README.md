# Terraform Enterprise on GKE

The GKE deployment uses three CLI-driven HCP Terraform workspaces applied in order:

| Layer | Workspace | Contents |
|---|---|---|
| [`infra/`](infra/) | `tfe-hvd-gke-infra` | `10.2.0.0/16` VPC plan, private GKE nodes, Cloud NAT, Cloud SQL, Memorystore, GCS, static public IP, TFE/external-dns service accounts |
| [`addons/`](addons/) | `tfe-hvd-gke-addons` | external-dns `1.21.1` with GKE Workload Identity |
| [`tfe/`](tfe/) | `tfe-hvd-gke-tfe` | TFE chart `1.6.10`, Kubernetes secrets, Terraform-owned public LoadBalancer Service |

Enable infra remote-state sharing to the addons and tfe workspaces before planning downstream layers.

## Networking and cluster choices

- Primary node range: `10.2.0.0/20`.
- Pod secondary range: `10.2.128.0/18`.
- Service secondary range: `10.2.80.0/20`.
- Control-plane range: `10.2.96.0/28`.
- Private Service Access: `10.2.240.0/20`.
- Nodes are private and use Cloud NAT. The control-plane endpoint is public for hosted HCP Terraform runs.
- `gke_kubernetes_version` is required and selects the initial control-plane version from the current `REGULAR` channel. The node pool inherits that version at creation and follows channel auto-upgrades; specifying both an exact node version and `auto_upgrade=true` would create perpetual drift. Nodes default to `e2-standard-8` because chart `1.6.10` requests 4 vCPU and 8 GiB for TFE; a four-vCPU node has less than 4 vCPU allocatable after GKE system reservations.

The pinned HVD module cannot pin Kubernetes and forces preemptible nodes when it creates the cluster. The infra layer therefore owns the cluster and node pool, then uses module `0.1.0` in existing-cluster mode for backing services and TFE Workload Identity.

## Deploy

```sh
cd infra && terraform init && terraform apply
cd ../addons && terraform init && terraform apply
cd ../tfe && terraform init && terraform apply
```

Destroy in reverse order. Retrieve operator credentials when needed:

```sh
gcloud container clusters get-credentials "<prefix>-tfe-gke" \
  --region "australia-southeast1" --project "<project-id>"
kubectl -n tfe get pods
kubectl -n tfe get service terraform-enterprise-lb -o yaml
kubectl -n external-dns logs deployment/external-dns
```

## external-dns control and data flow

1. Infra creates a Google service account and grants it project-level `roles/dns.admin`; Cloud DNS cannot scope that role to one managed zone with a zone IAM policy.
2. Infra grants `roles/iam.workloadIdentityUser` only to `serviceAccount:<project>.svc.id.goog[external-dns/external-dns]`.
3. The addons chart creates that KSA with `iam.gke.io/gcp-service-account=<GSA email>`. GKE's metadata server exchanges the projected KSA token for short-lived Google credentials; no JSON key exists.
4. external-dns watches Kubernetes Services only. `domainFilters` limits desired records to the infra-provided zone and `txtOwnerId` is the cluster name.
5. The TFE chart creates Service `tfe/terraform-enterprise` as type `ClusterIP` for in-cluster traffic. Chart `1.6.10` cannot render `loadBalancerSourceRanges`, and `kubernetes_manifest` cannot adopt a Helm-owned object, so public ingress is a separate Terraform-owned Service.
6. `kubernetes_service_v1.tfe_load_balancer` creates Service `tfe/terraform-enterprise-lb` as type `LoadBalancer` selecting `app=terraform-enterprise`, assigns the reserved static external IP, sets `spec.loadBalancerSourceRanges` (GKE programs the load balancer firewall for those CIDRs), and adds `external-dns.alpha.kubernetes.io/hostname=<tfe_fqdn>`.
7. GKE publishes the Service ingress IP. external-dns reads the annotation plus ingress status, calls the Cloud DNS API with short-lived GSA credentials, and reconciles A and TXT records. With `policy=sync`, deleting the Service removes records owned by this TXT owner.
8. A client resolves Cloud DNS, connects to the public GKE LoadBalancer on TCP/443, passes the source-range check, and reaches the TFE pod on 8443. TFE then uses private VPC paths to Cloud SQL and Memorystore and keyless Workload Identity to GCS. The TFE layer appends Memorystore's instance CA to the general TFE CA bundle so server-authenticated Redis TLS validates successfully.

Validate the full path after apply:

```sh
kubectl -n tfe get service terraform-enterprise-lb \
  -o jsonpath='{.metadata.annotations.external-dns\.alpha\.kubernetes\.io/hostname}{"\n"}{.spec.loadBalancerSourceRanges}{"\n"}{.status.loadBalancer.ingress[0].ip}{"\n"}'
kubectl -n external-dns logs deployment/external-dns --since=10m
gcloud dns record-sets list --zone "<zone-resource-name>" --filter='type=(A TXT)'
dig +short "<tfe-fqdn>"
curl --fail --show-error "https://<tfe-fqdn>/_health_check"
```

## Security limits

This is not a production platform. TFE has one replica and a public load balancer. The GKE endpoint is public for hosted runs. Kubernetes provider operations use the HCP run identity's GKE access token, which has broad cluster capability through `roles/container.admin`. Secrets are materialized in state and Kubernetes Secrets. external-dns has project-wide DNS administration and destructive `sync` policy. Network Policy, Binary Authorization, workload admission policy, observability, tested restore, DR, and a private execution agent are not included.