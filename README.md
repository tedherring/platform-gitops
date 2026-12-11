# platform-gitops

GitOps control plane: Argo CD bootstrap, cluster registrations, and AppProjects
for the kind-based platform.

## Layout

- `bootstrap/` — vendored Argo CD install manifest + `root-app.yaml`
  (app-of-apps that manages everything in `argocd/`)
- `argocd/` — AppProject, Applications, and the Argo CD self-management app
- `cluster/` — kind cluster definitions
- `docs/` — architecture, workflow, cluster inventory, runbook

Workload manifests live in the separate `apps-gitops` repo.

## Docs

- [Architecture](docs/architecture.md)
- [GitOps workflow](docs/gitops-workflow.md)
- [Cluster inventory](docs/clusters.md)
- [Runbook](docs/runbook.md)
- [Roadmap](docs/roadmap.md)
