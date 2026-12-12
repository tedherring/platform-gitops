# Local access — nice URLs for cluster UIs

How to reach services running in the k3d clusters from a browser on the Mac
using real hostnames like `hello.lab` / `vault.lab:8080`.

## How it works

```
browser → DNS (*.lab → 127.0.0.1) → host port → serverlb (nginx) →
server node :same port → kube-proxy → Traefik → Ingress host rule → Service
```

- DNS only resolves the name to loopback; Traefik routes by HTTP `Host`
  header to the right Service via `Ingress` resources.
- k3d "LoadBalancer" services are NOT reachable from macOS — their
  EXTERNAL-IPs are docker-network container IPs. The `ports:` entries in
  `cluster/k3d/*.yaml` are what publish Traefik to the Mac.

## Port map

| Cluster  | Host port | For                          |
| -------- | --------- | ---------------------------- |
| apps     | 80, 443   | application UIs (`*.lab`)    |
| platform | 8080, 8443| platform UIs (`*.lab:8080`)  |

Platform services carry `:8080` because only one process can own `:80`.
Swap the port blocks in the two cluster YAMLs if you'd rather flip it.

## One-time DNS setup (dnsmasq wildcard)

```bash
brew install dnsmasq
```

`/opt/homebrew/etc/dnsmasq.conf`:

```
listen-address=127.0.0.1
bind-interfaces
address=/lab/127.0.0.1
```

```bash
sudo mkdir -p /etc/resolver
echo "nameserver 127.0.0.1" | sudo tee /etc/resolver/lab
brew services start dnsmasq
```

Verify: `dig +short hello.lab` → `127.0.0.1`. Every `*.lab` name now resolves;
no per-host entries needed.

> `.local` was avoided deliberately: macOS/Bonjour owns it for mDNS and it
> conflicts with dnsmasq. `lab` is clean. The cert-manager `*.local` plan in
> the roadmap should move to `*.lab` (or another non-mDNS TLD) for the same
> reason.

## Applying the port mappings

`ports:` is only read at cluster creation — the clusters must be recreated:

```bash
k3d cluster delete platform apps
k3d cluster create --config cluster/k3d/platform.yaml
k3d cluster create --config cluster/k3d/apps.yaml
docker network connect k3d-platform k3d-apps-serverlb
kubectl --kubeconfig ~/.kube/local-cluster-0.kubeconfig create namespace argocd
kubectl --kubeconfig ~/.kube/local-cluster-0.kubeconfig apply --server-side --force-conflicts -n argocd -f bootstrap/argocd/install.yaml
```

Then re-run the Argo CD bootstrap (repo credentials, `bootstrap/root-app.yaml`,
cluster registration) per `docs/runbook.md`. Stateful data in the clusters
(Vault Raft data, Harbor images) is lost — reseed per the runbook.

## Exposing a service

Any UI reachable via Traefik needs an `Ingress` with a `host:` matching the
name you want. Example already in the repo:
`apps-gitops/apps/applications/hello-world/base/ingress.yaml` →
`http://hello.lab` (apps cluster, port 80).

Platform-cluster services (Vault, Argo CD, Grafana, Harbor, Keycloak) need
ingresses on the **platform** cluster — they'll be reachable at
`http://<name>.lab:8080`.

Notes:

- Argo CD's own UI is `argocd-server` (ClusterIP, TLS :443 backend). Give it
  an Ingress with `host: argocd.lab`; Traefik terminates HTTP on :80 and
  proxies to the service — set
  `nginx.ingress.kubernetes.io/backend-protocol: HTTPS`-style annotation or
  use the argocd-server HTTP port if exposed.
- Vault's UI is served by Vault itself on :8200 — an Ingress to
  `svc/vault:8200` gives `http://vault.lab:8080/ui`.
- `kubectl port-forward` still works and is still needed for things without
  an Ingress (e.g. `svc/argocd-server 8080:443` until it gets one).

## HTTPS (later)

Publish is already in place for :443/:8443. When cert-manager issues `*.lab`
certs (see roadmap — update `*.local` → `*.lab`), add
`cert-manager.io/cluster-issuer` annotations to the Ingresses and Traefik
serves TLS automatically. Browsers will warn until then; HTTP on :80/:8080
needs no certs.
