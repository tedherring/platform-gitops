# Architecture

## Overview

Two GitOps repositories and two Kubernetes clusters, managed by a single
Argo CD instance.

```
                        ┌─────────────────────────────────────┐
                        │          platform cluster          │
                        │   (platform / control-plane)        │
                        │                                     │
                        │   Argo CD ── gitops-root (app-of-   │
                        │   apps) ── argocd (self-managed)    │
                        └──────────────┬──────────────────────┘
                                       │ deploys to
        ┌──────────────────────────────┼──────────────────────────────┐
        │                              │                              │
        ▼                              ▼                              ▼
 platform-gitops              apps-gitops                      apps cluster
 (registrations,              (workload manifests)           (workloads)
  bootstrap, projects)
```

## Repositories

| Repo | Contents | Role |
| ---- | -------- | ---- |
| `platform-gitops` | `bootstrap/` (vendored Argo CD install), `argocd/` (AppProject, Applications, root app) | Defines *what Argo manages* and *where it can deploy* |
| `apps-gitops` | `hello/` and future workloads | Pure workload manifests — no Argo knowledge required |

## Clusters

| Cluster | k3d config | Purpose |
| ------- | ---------- | ------- |
| `platform` | `cluster/k3d/platform.yaml` | Hosts Argo CD and platform services |
| `apps` | `cluster/k3d/apps.yaml` | Hosts application workloads |

Argo CD treats remote clusters as plain `destination.server` values — the same
`Application` manifests work unchanged against EKS, GKE, or any conformant
cluster. Only the cluster registration differs.

## Management layers

1. **`bootstrap/root-app.yaml`** (`gitops-root`) — app-of-apps. Syncs the
   `argocd/` directory, so every `Application`/`AppProject` change flows
   through git.
2. **`argocd/argocd.yaml`** — Argo CD manages its own install manifest
   (`bootstrap/argocd/install.yaml`, vendored and version-pinned). Automated
   sync with `prune: false` so runtime secrets are never deleted.
3. **`argocd/hello-app.yaml`** — workload app. Sources manifests from the
   *separate* `apps-gitops` repo and deploys them to the `apps` cluster.

## Secrets and credentials

- Git repository credentials are Argo CD `Secret` objects created via the UI
  or `argocd repo add` — never committed to git.
- The `apps` cluster registration (cluster secret in the `argocd` namespace)
  contains client certificates and lives only in the cluster, generated from
  the apps kubeconfig with its server rewritten to `k3d-apps-serverlb`.
