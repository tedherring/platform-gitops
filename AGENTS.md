# platform-gitops

Homelab-grade GitOps platform for **learning and portfolio purposes** — not
production. Keep things simple, documented, and reproducible; the docs in
`docs/` are part of the deliverable.

## Layout

- `cluster/k3d/` — k3d cluster definitions (`platform`, `apps`)
- `argocd/` — Argo CD Applications/AppProjects/AppSets
- `bootstrap/` — one-time install manifests (e.g. `bootstrap/argocd/`)
- `infrastructure/` — Terraform for things Argo CD can't manage (Vault
  engines/policies/auth — see `infrastructure/vault/`)
- `docs/` — local-access, runbook, clusters, roadmap (keep current)

## Conventions

- Workloads live in the `apps-gitops` repo; this repo is platform/cluster
  config. Both are GitOps-managed by Argo CD on the platform cluster.
- Argo CD has NO repo webhook — after pushing, sync manually:
  `kubectl --kubeconfig ~/.kube/local-cluster-0.kubeconfig -n argocd patch
  application <app> --type merge -p '{"operation":{"initiatedBy":{"username":"cli"},"sync":{}}}'`
- Local access pattern (`*.lab` hostnames, Traefik port map, HTTPS-backend
  ServersTransport gotchas): `docs/local-access.md` — read before adding
  ingresses.
- User prefers branches + PRs; discuss changes before committing.
