# Runbook

## Argo CD won't sync a repo — "authentication required: Repository not found"

The repo credential is missing or the PAT lacks access.

1. Verify the PAT covers the repo (GitHub → Settings → Developer settings →
   fine-grained tokens → repository access).
2. Re-add in the UI: Settings → Repositories → CONNECT REPO, or:

   ```bash
   argocd repo add <repo-url> --username <user> --password <pat>
   ```

## Application stuck `OutOfSync` with sync errors

```bash
kubectl -n argocd get application <name> -o jsonpath='{.status.conditions}'
```

Common causes: repo auth (above), project whitelist rejection (check
`AppProject` in `argocd/app-project.yaml`), or a resource failing server-side
validation.

## "metadata.annotations: Too long" on the applicationsets CRD

`kubectl apply` stores the full manifest in a `last-applied-configuration`
annotation; the applicationsets CRD exceeds the 256KB annotation limit.

- One-time fix: `kubectl apply --server-side --force-conflicts -f bootstrap/argocd/install.yaml`
- Ongoing: the `argocd` Application uses the `Replace=true` sync option, which
  avoids the patch/annotation path.

## Force Argo CD to re-check git

```bash
kubectl -n argocd annotate application <name> argocd.argoproj.io/refresh=hard --overwrite
```

## Pod crash-looping in argocd namespace

```bash
kubectl -n argocd logs deploy/<name> --tail=50
kubectl -n argocd logs deploy/<name> --previous --tail=50
```

## Cluster unreachable in Argo UI

For kind clusters registered by container IP: recreate changed the IP —
regenerate the kubeconfig (`kind get kubeconfig --name <cluster>`), rewrite the
server to the new `docker inspect` IP, and re-apply the cluster secret.

## Rebuild kind-gitops from scratch

```bash
kind delete cluster --name gitops
kind create cluster --name gitops --config cluster/kind-config.yaml
kubectl apply -n argocd -f bootstrap/argocd/install.yaml   # use --server-side if CRD errors appear
```

Then re-add: repo credentials (UI/CLI), `bootstrap/root-app.yaml`, and the
`kind-apps` cluster secret. Everything else flows from git.
