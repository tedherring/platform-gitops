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
kubectl -n vault exec vault-0 -- env VAULT_ADDR=https://127.0.0.1:8200 VAULT_SKIP_VERIFY=true vault operator init -key-shares=1 -key-threshold=1
```

Save the unseal key and root token to the password manager, then unseal
(paste the key at the prompt; TLS is on, so skip-verify + https addr):

```bash
kubectl -n vault exec -it vault-0 -- env VAULT_ADDR=https://127.0.0.1:8200 VAULT_SKIP_VERIFY=true vault operator unseal
```

For subsequent unseals (e.g. after pod restart), same command — key comes
from the password manager.

If the PVC is deleted, Vault re-inits from scratch — old keys are useless.
UI: http://vault.lab:8080/ui (Ingress on the platform cluster — see
docs/local-access.md), or `kubectl -n vault port-forward svc/vault
8200:8200` → https://localhost:8200. Log in with the root token.

## Vault configuration (engines, policies, auth roles)

Managed by Terraform in `infrastructure/vault/` — not by Argo CD, because
Vault has no operator/CRDs for its internal config. Vault serves HTTPS on
`vault.local` (cert issued by `private-ca`); for local CLI/Terraform access
the easiest path is a port-forward plus a hosts entry:

```bash
# /etc/hosts:  127.0.0.1 vault.local   (then port-forward below works with TLS)
kubectl --kubeconfig ~/.kube/local-cluster-0.kubeconfig -n vault port-forward svc/vault 8200:8200 &
export VAULT_ADDR=https://vault.local:8200
export VAULT_CACERT=~/pki/root-ca.crt
export VAULT_TOKEN=<root token from password manager>
```

Then `terraform plan`/`apply` in `infrastructure/vault/` picks up
`VAULT_ADDR`/`VAULT_TOKEN`/`VAULT_CACERT` from the environment.

State is local and gitignored. If the KV mount already exists (manual enable),
`terraform import vault_kv_secret_backend_v2.secret secret` first. Workload
auth uses the kubernetes auth role `hello-world` — never the root token.

### Reaching Vault from other clusters

`server.service.type: LoadBalancer` in the vault chart applies to ALL its
services (`vault`, `vault-active`, `vault-standby`) — they fight for the same
hostPort and svclb pods stay Pending. The base values disable
`active`/`standby`; keep them disabled.

The LB EXTERNAL-IP is the platform node container IP (e.g. `172.19.0.3`),
port is the service port (8200), reachable from other clusters only after the
`docker network connect` steps in `docs/clusters.md`. `kubectl exec` has no
`-e/--env` flag — pass env via `env` inside the container. TLS is on, so
in-pod CLI calls need skip-verify (cert is for `vault.local`, not localhost):
`kubectl exec vault-0 -- env VAULT_ADDR=https://127.0.0.1:8200 VAULT_SKIP_VERIFY=true VAULT_TOKEN="$VAULT_TOKEN" vault ...`.

## Injecting secrets into workloads (vault-secrets-webhook)

bank-vaults `vault-secrets-webhook` runs on the **apps** cluster (common-service
`vault-secrets-webhook`, manifests pre-rendered in
`apps/common-services/vault-secrets-webhook/overlays/apps/webhook.yaml` — the
OCI chart needs ghcr auth Argo doesn't have, so it ships as kustomize output;
regenerate with `helm template` if upgrading). It mutates pods at creation:
`vault-env` wraps the container command, fetches secrets from Vault at startup,
sets env vars in-process, then execs the real command and flushes the token.

Per-app contract (see `apps-gitops/.../hello-world/base/deployment.yaml`):

```yaml
annotations:
  vault.security.banzaicloud.io/vault-addr: "https://vault.local:8200"
  vault.security.banzaicloud.io/vault-role: "hello-world"   # kubernetes auth role
  vault.security.banzaicloud.io/vault-path: "kubernetes"    # auth mount path
  vault.security.banzaicloud.io/vault-tls-secret: "vault-tls-ca"  # CA cert secret in pod ns
env:
  - name: GREETING
    value: "vault:secret/data/apps/hello-world/config#greeting"
spec:
  hostAliases:                       # vault.local -> Vault LB IP (node container IP)
    - ip: "172.19.0.3"
      hostnames: ["vault.local"]
```

Gotchas:

- `kubectl exec ... env` shows the raw `vault:...` reference — that IS the
  resolved state from outside; `vault-env` resolves in-process. A pod that
  can't auth/fetch crash-loops at startup — that is the failure signal.
- No k8s Secret or `/vault/secrets` file is ever created; nothing plaintext
  lands in etcd or the pod spec.
- The webhook needs TLS: cert-manager runs on **both** clusters and issues its
  `Certificate` in the `vault` namespace. Webhook pods must be healthy BEFORE
  annotated workloads roll, or the API server rejects pod creation.
- Vault serves HTTPS (`vault.local`, private-ca cert). `vault-tls-secret`
  mounts a Secret containing `ca.crt` (the root CA — public cert, committed
  per-app as `vault-ca-secret.yaml`) and sets `VAULT_CACERT` in the pod.
- `hostAliases` maps `vault.local` to the Vault LB IP — it changes on cluster
  recreate; update it with `vault-addr` (see full rebuild, step 7).

### Vault TLS gotchas (chart 0.35.0)

- With `server.ha.raft.enabled`, the listener config lives in
  **`server.ha.raft.config`** — `server.ha.config` is silently ignored.
- **`global.tlsDisable: false`** is required or probes/env/ports stay `http`.
- TLS cert/key come from the `vault-tls` secret via `server.extraVolumes`
  (mounted at `/vault/userconfig/vault-tls/`).
- StatefulSet is `OnDelete`: config changes need `kubectl delete pod vault-0`,
  and every restart **seals** Vault — unseal with the password-manager key
  (`VAULT_ADDR=https://127.0.0.1:8200 VAULT_SKIP_VERIFY=true vault operator
  unseal`).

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

## Full rebuild (both clusters)

Order matters — Vault lives on platform, workloads on apps, and the bridges
between them are manual. Recreating a cluster wipes its PVCs (Vault data,
sealed state, all secrets) and breaks `docker network connect` links.

### 1. Recreate clusters

```bash
k3d cluster delete platform apps   # if they exist
k3d cluster create --config cluster/k3d/platform.yaml
k3d cluster create --config cluster/k3d/apps.yaml
```

### 2. Bridge the docker networks (order: platform first is fine either way)

```bash
docker network connect k3d-platform k3d-apps-serverlb    # Argo → apps API
docker network connect k3d-platform k3d-apps-agent-0     # apps pods → Vault LB IPs
docker network connect k3d-platform k3d-apps-server-0
```

Node container names may differ if node counts change — check with
`docker ps --filter name=k3d-apps`.

### 3. Kubeconfigs + Argo CD bootstrap (platform)

```bash
rm -f ~/.kube/local-cluster-0.kubeconfig ~/.kube/local-cluster-1.kubeconfig
k3d kubeconfig write platform --output ~/.kube/local-cluster-0.kubeconfig
k3d kubeconfig write apps --output ~/.kube/local-cluster-1.kubeconfig
kubectl --kubeconfig ~/.kube/local-cluster-0.kubeconfig create namespace argocd
kubectl --kubeconfig ~/.kube/local-cluster-0.kubeconfig apply --server-side --force-conflicts -n argocd -f bootstrap/argocd/install.yaml
kubectl --kubeconfig ~/.kube/local-cluster-0.kubeconfig apply -f bootstrap/root-app.yaml
```

### 4. Re-register the apps cluster in Argo CD

The cluster secret contains client certs — the apps cluster's CA is new after
recreate, so regenerate it. Follow "Registering apps with Argo CD" in
`docs/clusters.md` (kubeconfig server rewrite → `/tmp/apps-argocd.kubeconfig`
→ REST client config JSON → Secret `k3d-apps` in `argocd` ns).

### 5. Vault: init, unseal, config, secrets

The helm release installs Vault but it starts **sealed with no keys** (PVC was
wiped). Wait for `vault-0` Running, then:

```bash
kubectl --kubeconfig ~/.kube/local-cluster-0.kubeconfig -n vault exec vault-0 -- \
  env VAULT_ADDR=https://127.0.0.1:8200 VAULT_SKIP_VERIFY=true \
  vault operator init -key-shares=1 -key-threshold=1
```

Save key + root token to the password manager, then unseal (paste key at
the prompt):

```bash
kubectl --kubeconfig ~/.kube/local-cluster-0.kubeconfig -n vault exec -it vault-0 -- \
  env VAULT_ADDR=https://127.0.0.1:8200 VAULT_SKIP_VERIFY=true vault operator unseal
```

Then rebuild config + seed the demo secret. Add `127.0.0.1 vault.local` to
`/etc/hosts` first so TLS verification works through the port-forward:

```bash
kubectl --kubeconfig ~/.kube/local-cluster-0.kubeconfig -n vault port-forward svc/vault 8200:8200 &
export VAULT_ADDR=https://vault.local:8200 VAULT_CACERT=~/pki/root-ca.crt
export VAULT_TOKEN=<root token from password manager>
cd infrastructure/vault
terraform apply
vault kv put secret/apps/hello-world/config greeting=hello-from-vault
```

If terraform errors on resources it thinks exist (state is stale vs the fresh
Vault), `terraform state rm <addr>` the offenders and re-apply — or
`terraform apply -refresh-only` first.

### 6. Private CA: recreate the root-ca secret

The CA key is in the password manager, not git. Restore `root-ca.key` +
`root-ca.crt` to `~/pki/`, then:

```bash
kubectl --kubeconfig ~/.kube/local-cluster-0.kubeconfig -n cert-manager \
  create secret tls root-ca --cert=~/pki/root-ca.crt --key=~/pki/root-ca.key
```

If the password-manager copy is lost, regenerate (new CA — all previously
issued certs die with the old clusters anyway):

```bash
mkdir -p ~/pki && cd ~/pki
openssl genrsa -out root-ca.key 4096
openssl req -x509 -new -nodes -key root-ca.key -sha256 -days 3650 \
  -subj "/CN=homelab-root-ca" -out root-ca.crt
```

Then re-run the `create secret tls` above and save the new key.

### 7. Fix Vault's reachable address

Vault's LoadBalancer EXTERNAL-IP is a platform **node container IP** — it
changes on recreate. Find the new one:

```bash
kubectl --kubeconfig ~/.kube/local-cluster-0.kubeconfig -n vault \
  get svc vault -o jsonpath='{.status.loadBalancer.ingress[0].ip}'
```

Update `vault-addr` AND the `hostAliases` IP in
`apps-gitops/apps/applications/hello-world/base/deployment.yaml`, commit,
push — and update any `/etc/hosts` entries (`vault.local`, `*.lab` per
`docs/local-access.md`).

The same IP-churn applies to the **edge proxy**: the platform Traefik
LoadBalancer IP that `apps-gitops` `edge/platform-traefik.yaml` forwards
to (`TCP:<ip>:80` in the socat args) changes on recreate. Get it with
`kubectl --kubeconfig ~/.kube/local-cluster-0.kubeconfig -n kube-system
get svc traefik -o jsonpath='{.status.loadBalancer.ingress}'` and update
the Deployment args.

### 8. Let GitOps converge

Everything else flows from git: `gitops-root` → appsets → cert-manager (both
clusters), vault, webhook, hello-world. Verify:

```bash
kubectl --kubeconfig ~/.kube/local-cluster-0.kubeconfig get applications -n argocd
kubectl --kubeconfig ~/.kube/local-cluster-1.kubeconfig -n vault get pods
kubectl --kubeconfig ~/.kube/local-cluster-1.kubeconfig -n hello-world get pods
kubectl --kubeconfig ~/.kube/local-cluster-1.kubeconfig -n hello-world exec deploy/hello -- env | grep GREETING
```

Webhook-injected pods crash-loop until Vault is unsealed AND reachable AND the
secret re-seeded — that ordering (steps 5 before 8 converging) is the usual
rebuild failure.

### 9. Post-converge manual steps

GitOps can't create these — they're secrets or excluded resource kinds:

- **`grafana-admin`** secret in `monitoring` ns (platform) — recreate per
  `apps-gitops/apps/common-services/monitoring/base/values.yaml` comment.
- **`wildcard-lab-tls` copies** on the apps cluster — cert-manager reissues
  the platform secret automatically, but the `edge` and `hello-world`
  namespace copies must be re-applied (command in
  `docs/local-access.md` → "The wildcard cert").
- **kube-prometheus-stack CRDs**: several operator CRDs exceed the 256KB
  `last-applied-configuration` annotation limit. `ServerSideApply=true`
  is set on the common-services appset, but if the first sync still fails
  with `metadata.annotations: Too long`, pre-apply the six large CRDs
  manually (`kubectl apply --server-side --force-conflicts` against the
  chart's `crds/` dir) and re-sync. Also: if the operator starts before
  the CRDs exist it never watches for them — `kubectl -n monitoring
  rollout restart deploy/monitoring-kube-prometheus-operator` after they
  land.

## Rebuild a single cluster

For recreating just `platform` or just `apps` (not both), follow the relevant
subset of "Full rebuild" above — but note the cross-cluster steps still apply:
recreating `apps` requires re-running all three `docker network connect`
commands AND re-registering the cluster secret in Argo (new CA). Recreating
`platform` alone keeps apps registered but wipes Vault + the CA — redo steps
5–7 of the full rebuild.
