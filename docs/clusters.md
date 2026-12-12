# Cluster inventory

Local dev clusters run on [k3d](https://k3d.io) — k3s inside Docker. Cluster
definitions live in `cluster/k3d/` and are created with:

```bash
k3d cluster create --config cluster/k3d/platform.yaml
k3d cluster create --config cluster/k3d/apps.yaml
```

Each cluster gets its own docker network (`k3d-platform`, `k3d-apps`). To let
the platform cluster reach the apps API for Argo CD registration, bridge the
apps load balancer onto the platform network once after creating `apps`:

```bash
docker network connect k3d-platform k3d-apps-serverlb
```

Kubeconfigs are written per-cluster (not merged into `~/.kube/config`).
See `docs/local-access.md` for publishing Traefik to the Mac and reaching
services at `*.lab` hostnames.
`k3d kubeconfig write --output` **merges** into an existing file rather than
overwriting — delete the target file first if it contains stale entries:

```bash
rm ~/.kube/local-cluster-0.kubeconfig ~/.kube/local-cluster-1.kubeconfig
k3d kubeconfig write platform --output ~/.kube/local-cluster-0.kubeconfig
k3d kubeconfig write apps --output ~/.kube/local-cluster-1.kubeconfig
```

> Note: `docker network connect` does not survive `k3d cluster delete apps` +
> recreate — re-run it after recreating the apps cluster.

### Pod-to-platform networking

`k3d-apps-serverlb` only bridges the API path (Argo → apps). For apps pods to
reach platform services (e.g. Vault's LoadBalancer IPs, which are the platform
node container IPs on `k3d-platform`), the apps **node** containers must join
the platform network too:

```bash
docker network connect k3d-platform k3d-apps-agent-0
docker network connect k3d-platform k3d-apps-server-0
```

Caveat: both clusters use the same flannel pod CIDR (`10.42.0.0/16`), so
pod IPs collide across clusters — only node-IP service access (LoadBalancer
EXTERNAL-IPs) is safe. Also re-run these connects after recreating `apps`.

## platform (platform cluster)

- **Config**: `cluster/k3d/platform.yaml` — 1 server + 1 agent
- **Runs**: Argo CD (all components), Vault, Grafana, Harbor, Keycloak
- **kubectl**:

  ```bash
  kubectl --kubeconfig ~/.kube/local-cluster-0.kubeconfig get nodes
  ```

## apps (workload cluster)

- **Config**: `cluster/k3d/apps.yaml` — 1 server + 1 agent
- **Runs**: application workloads deployed by Argo CD
- **kubectl**:

  ```bash
  kubectl --kubeconfig ~/.kube/local-cluster-1.kubeconfig get nodes
  ```

## Argo CD access

```bash
kubectl --kubeconfig ~/.kube/local-cluster-0.kubeconfig -n argocd port-forward svc/argocd-server 8080:443
```

Open `https://localhost:8080`. Admin password:

```bash
kubectl --kubeconfig ~/.kube/local-cluster-0.kubeconfig -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d; echo
```

## Registering apps with Argo CD

k3d kubeconfigs point at `https://0.0.0.0:<port>`, unreachable from inside the
platform cluster. Instead of rewriting to a container IP (the kind approach),
use the apps cluster's load-balancer hostname — `k3d-apps-serverlb` resolves
on the shared docker network via the `docker network connect` step above. Its
TLS cert (the cluster's own `k3s-server-ca` cert) covers that name.

1. Rewrite the server in a copy of the apps kubeconfig (k3d uses
   `https://0.0.0.0:<port>`, not `127.0.0.1`):

   ```bash
   sed -E 's#server: https://(127\.0\.0\.1|0\.0\.0\.0):[0-9]+#server: https://k3d-apps-serverlb:6443#' \
     ~/.kube/local-cluster-1.kubeconfig > /tmp/apps-argocd.kubeconfig
   ```

2. Verify the platform cluster can reach it:

   ```bash
   kubectl --kubeconfig ~/.kube/local-cluster-0.kubeconfig -n argocd \
     run curl-test --rm -i --image=curlimages/curl --restart=Never -- \
     curl -sk https://k3d-apps-serverlb:6443/version
   ```

3. Generate the cluster-registration Secret and apply it to `argocd` on the
   platform cluster. The `config` field is **not** a kubeconfig — it is a
   Kubernetes REST client config JSON:

   ```json
   {
     "tlsClientConfig": {
       "insecure": false,
       "caData": "<cluster certificate-authority-data>",
       "certData": "<user client-certificate-data>",
       "keyData": "<user client-key-data>"
     }
   }
   ```

   All three `*Data` values are copied verbatim (already base64) from the
   kubeconfig's `clusters[].cluster` and `users[].user` fields. Do not embed a
   full kubeconfig — Argo ignores it and TLS verification fails with
   "certificate signed by unknown authority". The secret contains client
   certificates — never commit it to git.

   `argocd cluster add` cannot be used here: it creates the ServiceAccount
   client-side (the serverlb hostname doesn't resolve on the Mac) and
   validates server-side. Generate the Secret manually instead — convert the
   kubeconfig YAML to JSON (ruby ships with macOS), then build the Secret:

   ```bash
   ruby -ryaml -rjson -e 'puts JSON.generate(YAML.load_file("/tmp/apps-argocd.kubeconfig"))' > /tmp/apps-argocd.json
   ```

   Then emit a Secret with `name: k3d-apps`, `server` from the kubeconfig,
   labels `argocd.argoproj.io/secret-type: cluster` +
   `argocd.argoproj.io/cluster-type: kubernetes`, and `config` set to the
   `tlsClientConfig` JSON above (fields pulled from `clusters[0].cluster` and
   `users[0].user` in `/tmp/apps-argocd.json`).
