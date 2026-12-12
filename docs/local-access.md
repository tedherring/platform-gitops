# Local access — nice URLs for cluster UIs

How to reach services running in the k3d clusters from a browser on the Mac
using real hostnames: `https://<app>.<cluster>.lab` (e.g.
`https://grafana.platform.lab`, `https://hello.apps.lab`).

## Architecture — single edge

```
browser → DNS (*.lab → 127.0.0.1) → Mac :443 → apps-cluster Traefik
    ├─ <app>.apps.lab      → Ingress → Service (same cluster)
    └─ <app>.platform.lab  → edge IngressRoute → platform-traefik Service
         → socat proxy pod → platform Traefik :80 → Ingress/IngressRoute
           → Service → pod (HTTPS backends via ServersTransport)
```

- The **apps-cluster Traefik is the only public ingress** (`:80`/`:443` on
  the Mac). One wildcard `*.lab` cert (private-ca) covers every host.
- Platform services are reached by proxying to the platform cluster's own
  Traefik over the shared docker network — Host header is preserved, so
  platform-side Ingresses match on the full `<app>.platform.lab` name.
- Platform Traefik is *also* still published on Mac `:8080`/`:8443` as a
  fallback/direct path (e.g. `https://argocd.platform.lab:8443`), but the
  canonical URLs are the edge ones.

## Live URLs

| URL | Service | Cluster | Backend |
| --- | --- | --- | --- |
| `https://hello.apps.lab` | hello-world demo | apps | HTTP |
| `https://grafana.platform.lab` | Grafana | platform | HTTP |
| `https://argocd.platform.lab` | Argo CD UI | platform | HTTPS (self-signed) |
| `https://vault.platform.lab` | Vault UI/API | platform | HTTPS (private-ca) |

## Port map

| Cluster  | Host ports | Role |
| -------- | ---------- | ---- |
| apps     | 80, 443    | the edge — all `*.lab` traffic |
| platform | 8080, 8443 | direct/fallback access only |

`ports:` is only read at cluster creation — see `docs/runbook.md` for
recreates.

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
sudo brew services start dnsmasq   # root required: binds privileged :53
```

Verify: `dscacheutil -q host -a name hello.apps.lab` → `ip_address: 127.0.0.1`
(`dig` bypasses `/etc/resolver` — it reads `/etc/resolv.conf` directly).
Every `*.lab` name resolves; no per-host entries needed.

> `.local` was avoided deliberately: macOS/Bonjour owns it for mDNS and it
> conflicts with dnsmasq.

## The wildcard cert (`wildcard-lab-tls`)

- Issued by `private-ca` on the **platform** cluster
  (`platform-gitops/argocd/wildcard-lab-cert.yaml`, synced by gitops-root
  into the `argocd` namespace).
- cert-manager does not run an issuer on the apps cluster, so the resulting
  TLS secret is **copied by hand** to apps-cluster namespaces that serve
  TLS ingresses: `edge` (TLSStore default cert) and each app namespace
  with a `tls:` Ingress block (currently `hello-world`).
- Copy command (run after the cert exists and namespaces exist):

```bash
for ns in edge hello-world; do
  kubectl --kubeconfig ~/.kube/local-cluster-0.kubeconfig -n argocd get secret wildcard-lab-tls -o json | python3 -c "import json,sys; d=json.load(sys.stdin); d['metadata']={'name':'wildcard-lab-tls','namespace':'$ns'}; print(json.dumps(d))" | kubectl --kubeconfig ~/.kube/local-cluster-1.kubeconfig apply -f -
done
```

- Renewal: cert-manager rotates the platform secret; the apps copies go
  stale. Re-run the copy after renewals (or automate — see TODO below).

## Exposing a service

### Apps-cluster service → `<app>.apps.lab`

Add an Ingress in the app's manifests with `host: <app>.apps.lab` and a
`tls:` block referencing `wildcard-lab-tls` (copy the secret into the app
namespace first — see above). Example:
`apps-gitops/apps/applications/hello-world/base/ingress.yaml`.

### Platform-cluster service → `<app>.platform.lab`

Add an Ingress (plain HTTP backend) or IngressRoute (HTTPS backend) **on
the platform cluster** with `host: <app>.platform.lab`. The edge forwards
it automatically — nothing else needed. Examples:
`apps-gitops/apps/common-services/{vault,monitoring}/overlays/platform/manifests/ingress.yaml`,
`platform-gitops/argocd/ingress-argocd.yaml`.

## Traefik gotchas (all cost real debugging time)

- **IngressRoute `tls: {}` binds websecure ONLY.** A route with `tls` set
  gets no plain-HTTP router, even if `web` is listed in `entryPoints`.
  The edge hop arrives on platform Traefik's `web` (:80), so TLS-backend
  services need TWO IngressRoutes — see `argocd-web` vs `argocd` in
  `platform-gitops/argocd/ingress-argocd.yaml`.
- **`service.*` annotations go on the Service, not the Ingress** — the
  kubernetesingress provider ignores them on Ingress. Helm-managed
  services get them via chart values.
- **ServersTransport references differ by provider**: IngressRoute
  (same namespace) → plain name (`argocd-tls-transport`); Service
  annotations → namespace-qualified (`vault-vault-tls-transport@kubernetescrd`).
  Any `@kubernetescrd` suffix on an IngressRoute ref is parsed as a
  cross-namespace `ns-name@` ref and rejected.
- **rootCAs secrets need `ca.crt` or `tls.ca`** — `tls.crt` alone is not
  accepted as a trust anchor.
- **EndpointSlice/Endpoints port names must match the Service port
  name** or Traefik finds no route (503). And **Argo CD excludes
  Endpoints/EndpointSlice from management** (`argocd-cm`
  `resource.exclusions`) — that's why the edge uses a proxy pod instead
  of manual endpoints.
- **`dig` ignores /etc/resolver** — verify DNS with `dscacheutil` or curl.

## HTTPS backends (Vault, Argo CD)

Several platform services serve HTTPS themselves. Traefik → backend needs:

1. Scheme: auto-detected when the **Service port is named `https`**;
   otherwise the `service.serversscheme` annotation.
2. `service.*` annotations on the **Service** (see above).
3. A `ServersTransport` CRD with `serverName` (must match a cert SAN) +
   `rootCAs` pointing at a secret with `ca.crt`.

## The edge hop (`*.platform.lab` forwarding)

`apps-gitops/apps/common-services/edge/overlays/apps/`:

- `ingressroute.yaml` — TLSStore `default` (wildcard cert) + IngressRoute
  matching `^[a-z0-9-]+\.platform\.lab$` → Service `platform-traefik:80`.
- `platform-traefik.yaml` — `socat` proxy Deployment → `172.19.0.3:80`
  (platform Traefik's docker-network LB IP) + selector Service.

The proxy target IP is assigned by docker at cluster creation — if the
platform cluster is recreated, update `TCP:172.19.0.3:80` in the
Deployment args (also noted in `docs/runbook.md`).

## TODO: externally-managed secrets

Several Secrets in this setup are created or copied by hand and will need
to be replaced with an external secrets mechanism (External Secrets
Operator or Vault injection) before this is production-shaped:

- `wildcard-lab-tls` — wildcard `*.lab` cert, issued on platform and copied
  to apps-cluster namespaces (`edge`, `hello-world`, ...)
- `grafana-admin` — Grafana admin credentials (monitoring ns)
- `root-ca` — private CA cert+key in the platform `cert-manager` ns
  (issuer secret; currently manual, never in git)
- `argocd-server-ca` — embedded in `argocd/ingress-argocd.yaml` as
  `stringData`; fine for a self-signed lab cert, but the pattern should
  not spread
