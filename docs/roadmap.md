# Platform roadmap

Homelab-grade GitOps platform, built for learning and portfolio purposes.
Everything runs locally on the dev Mac; designed to migrate to managed
Kubernetes later without re-architecting.

## Decisions

| Decision | Choice | Rationale |
| -------- | ------ | --------- |
| Local clusters | kind → k3d (multi-cluster) | k3d gives k3s clusters with multi-node support inside Docker; closer to production k3s than kind |
| CI | GitHub Actions + self-hosted runner | Free, integrated; self-hosted runner reaches local Harbor without tunnels |
| SSO/IdP | Keycloak | Self-hosted OIDC/SAML; Okta is SaaS-only and unnecessary locally |
| Secrets | HashiCorp Vault (dev/Raft mode) | Resume-relevant; prod-grade later |
| Observability | Grafana + Prometheus | Self-hosted equivalent of the Datadog stack |
| Registry | Harbor | Self-built images with scanning; CI push target |
| HTTPS | cert-manager + private CA | k8s-native; issues certs for `*.local` service names |
| Search (phase 3) | OpenSearch | Heavy (~2-4GB); fallback Meilisearch if RAM-constrained |
| Event bus (phase 3) | Kafka | App event pipeline into OpenSearch |

## Phase 1 — platform foundations

On the platform cluster (`platform`):

- [ ] Grafana + Prometheus (kube-prometheus-stack or Grafana Alloy/Agent stack)
- [x] Vault — Raft storage on platform, KV v2 + kubernetes auth managed by
  Terraform (`infrastructure/vault/`); manual init/unseal (see runbook)
- [ ] Harbor — registry with Trivy vulnerability scanning; ingress + TLS via cert-manager
- [x] cert-manager — both clusters; `private-ca` ClusterIssuer + `*.local`
  certs. Vault serves HTTPS on `vault.local`; workloads verify via
  `vault-tls-secret` CA injection. `*.lab` DNS wildcard + Traefik ingresses
  done for hello-world and Vault (see docs/local-access.md); remaining
  services (Grafana, Harbor, Keycloak, Argo CD UI) still need ingresses

## Phase 2 — identity and delivery

- [ ] Keycloak — realm, OIDC client for apps and Argo CD SSO (optional)
- [ ] GitHub Actions self-hosted runner — runs on the Mac or in-cluster
- [ ] CI pipeline: build app image → push to Harbor → bump tag in `apps-gitops`
- [ ] Argo CD Image Updater (optional) — auto-deploy new image tags
- [x] Vault secrets injected into workloads — bank-vaults
  `vault-secrets-webhook` on apps cluster; pods use `vault:` env refs +
  pod annotations (no k8s Secrets, no sidecars)

## Phase 3 — the application

- [ ] Third repo: app code (UI + API + DB)
- [ ] Kafka event pipeline: app emits events → consumer indexes into OpenSearch
- [ ] OpenSearch — search backend for the UI
- [ ] End-to-end story: CI builds image → Harbor → GitOps deploys → observability
  → secrets from Vault → SSO via Keycloak

## Infrastructure track

- [x] Migrate kind clusters → k3d clusters (`platform`, `apps`) — configs in
  `cluster/k3d/`, separate docker networks bridged via serverlb
- [x] Reinstall Argo CD on `platform`, re-register `apps` cluster, update
  `destination.server` values
- [ ] Later (optional): k3s on a cheap VPS for always-on availability and
  public reachability (real domain + Let's Encrypt)

## Migration path to managed k8s

Everything is git-defined; moving to EKS/GKE/k3s-VPS requires only:

1. New cluster credentials → Argo CD cluster secret
2. Update `destination.server` values if needed
3. Backup/restore stateful data (Vault secrets, Harbor images, Grafana dashboards)
   — or rebuild from git-provisioned config
4. Real domain + public CA for ingress/TLS
