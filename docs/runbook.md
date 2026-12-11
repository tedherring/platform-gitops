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

## Vault is sealed after (re)install

Raft mode requires manual init + unseal — it is not git-managed.

```bash
kubectl -n vault exec vault-0 -- vault operator init -key-shares=1 -key-threshold=1 | tee ~/vault-init-keys.txt
```

Save the unseal key and root token to a password manager, then delete the
file. Unseal without echoing the key:

```bash
VAULT_KEY=$(awk '/Unseal Key 1:/{print $NF}' ~/vault-init-keys.txt)
kubectl -n vault exec vault-0 -- vault operator unseal "$VAULT_KEY" </dev/null
```

If the PVC is deleted, Vault re-inits from scratch — old keys are useless.
UI: `kubectl -n vault port-forward svc/vault 8200:8200` → https://localhost:8200,
log in with the root token.

## Vault configuration (engines, policies, auth roles)

Managed by Terraform in `infrastructure/vault/` — not by Argo CD, because
Vault has no operator/CRDs for its internal config. Requires the port-forward
above and the root token:

```bash
cd infrastructure/vault
VAULT_TOKEN=$(awk '/Initial Root Token:/{print $NF}' ~/vault-init-keys.txt) terraform plan
VAULT_TOKEN=$(awk '/Initial Root Token:/{print $NF}' ~/vault-init-keys.txt) terraform apply
```

State is local and gitignored. If the KV mount already exists (manual enable),
`terraform import vault_kv_secret_backend_v2.secret secret` first. Workload
auth uses the AppRole role `hello-world` — never the root token.

### Reaching Vault from other clusters

`server.service.type: LoadBalancer` in the vault chart applies to ALL its
services (`vault`, `vault-active`, `vault-standby`) — they fight for the same
hostPort and svclb pods stay Pending. The base values disable
`active`/`standby`; keep them disabled.

The LB EXTERNAL-IP is the platform node container IP (e.g. `172.19.0.3`),
port is the service port (8200), reachable from other clusters only after the
`docker network connect` steps in `docs/clusters.md`. `kubectl exec` has no
`-e/--env` flag — pass env via `env` inside the container:
`kubectl exec vault-0 -- env VAULT_TOKEN="$VAULT_TOKEN" vault ...`.

AppRole login returns `client_token` under `auth`, not `data` —
`vault write -field=client_token` fails; parse `-format=json` output instead.
Generate a secret_id with `vault write -force -field=secret_id
auth/approle/role/<role>/secret-id`.

## Cluster unreachable in Argo UI

For k3d clusters registered via `k3d-<name>-serverlb`: if the cluster was
recreated, the load balancer container is new — re-run
`docker network connect k3d-platform k3d-<name>-serverlb`, regenerate the
kubeconfig (`k3d kubeconfig write <name>`), rewrite the server to the new
serverlb hostname, and re-apply the cluster secret (format details in
`docs/clusters.md`).

Gotchas: `kubectl config set-cluster` wipes sibling cluster fields (CA data,
insecure flag) — edit the kubeconfig YAML directly instead. And the secret's
`config` field is a REST client config, not a kubeconfig — see `clusters.md`.

## Rebuild the platform cluster from scratch

```bash
k3d cluster delete platform
k3d cluster create --config cluster/k3d/platform.yaml
docker network connect k3d-platform k3d-apps-serverlb   # if apps exists
k3d kubeconfig write platform --output ~/.kube/local-cluster-0.kubeconfig
kubectl --kubeconfig ~/.kube/local-cluster-0.kubeconfig create namespace argocd
kubectl --kubeconfig ~/.kube/local-cluster-0.kubeconfig apply --server-side --force-conflicts -n argocd -f bootstrap/argocd/install.yaml
```

Then re-add: repo credentials (UI/CLI), `bootstrap/root-app.yaml`, and the
`apps` cluster secret. Everything else flows from git.
