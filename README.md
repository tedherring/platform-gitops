# k8s-gitops

GitOps platform repository for Kubernetes clusters — the single source of truth
for cluster addons, workloads, guardrails, and infrastructure.

Designed around the **app-of-apps** pattern: one root Argo CD `Application`
syncs everything else in this repo.

## Layout

```
argocd/                  # Argo CD bootstrap: AppProject + root app + child apps
cluster/                 # kind cluster definitions for local dev
platform/                # cluster addons managed as Helm releases (Datadog,
                         # Prometheus, ingress-nginx)
services/                # application workloads on the golden path
policies/                # OPA/conftest guardrails enforced in CI
infrastructure/          # Terragrunt/Terraform for the clusters themselves
docs/                    # Architecture and runbook notes
```

## Golden path

A service on the golden path lives in `services/<name>/` with a `base/` and
`overlays/{dev,prod}`. Adding a service means:

1. `kubectl kustomize`-able manifests in `base/` (Deployment, Service, Ingress,
   NetworkPolicy, PodMonitor/ServiceMonitor)
2. An overlay per environment
3. One `Application` manifest under `argocd/applications/services/`

CI runs `conftest` against every manifest — policies in `policies/` reject
unlabeled resources, `latest` tags, missing resource limits, and privileged
containers before they ever reach the cluster.

## Local development

```bash
# kind cluster (1 control-plane + 2 workers)
kind create cluster --name gitops --config cluster/kind-config.yaml

# bootstrap Argo CD
kubectl create namespace argocd
kubectl apply -n argocd -f https://raw.githubusercontent.com/argoproj/argo-cd/stable/manifests/install.yaml

# point Argo CD at this repo (after pushing to a git remote)
argocd app create root \
  --repo <your-git-remote> \
  --path argocd/applications \
  --dest-server https://kubernetes.default.svc \
  --dest-namespace argocd
```

## Environments

| Env  | Cluster              | Purpose                        |
| ---- | -------------------- | ------------------------------ |
| dev  | kind / small VM      | Developer iteration            |
| prod | managed k8s (EKS/GKE)| Production                     |

Cluster definitions live in `infrastructure/live/<cloud>/<env>/` (Terragrunt).
The same GitOps repo targets every cluster — only the destination differs.
