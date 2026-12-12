# Learning backlog

Things we've built but not fully explained — pick items off when curious.
Each entry: what it is, why it matters, where it lives in the repos.

## Ingress / Traefik

- [ ] **Ingress vs IngressRoute vs Gateway API** — when to use the portable
  `networking.k8s.io` Ingress vs Traefik CRDs. We used IngressRoute for
  Argo CD because it expresses backend scheme + serversTransport natively.
  Gateway API (HTTPRoute/TLSRoute) is the vendor-neutral successor —
  Traefik has partial support; Envoy Gateway/Istio are the heavy options.
- [ ] **ServersTransport** — Traefik's backend-connection config: SNI
  `serverName`, `rootCAs`, `insecureSkipVerify`. Required whenever a
  backend serves its own TLS (Vault, Argo CD). Gotcha learned: rootCAs
  secrets need `ca.crt`/`tls.ca`, NOT `tls.crt`; IngressRoute refs are
  plain names, Service annotations need `ns-name@kubernetescrd`.
- [ ] **TLSStore / edge TLS** — how Traefik picks which cert to serve per
  host. We used a `default` TLSStore + cert-manager `Certificate` for
  `argocd.lab`. Compare with certResolver (ACME) flow.
- [ ] **EntryPoints** — `web`/`websecure`/`metrics` in k3s Traefik; how
  hostPort publishing in `cluster/k3d/*.yaml` maps container ports to
  the Mac.
- [ ] **Middlewares** — rate limiting, headers, auth forwardAuth — the
  next Traefik CRD worth playing with (e.g. basic-auth on Argo CD UI).

## TLS / PKI

- [ ] **Certificate chains end-to-end** — our setup has TWO TLS hops:
  browser→Traefik (private-ca cert) and Traefik→argocd-server (self-signed).
  Draw the chain for each `*.lab` service; understand where each cert is
  verified and which CA signs what.
- [ ] **SANs vs CN** — why `vault.local` needed hostAliases/IP mapping and
  why certs don't cover `*.lab` yet (no wildcard cert issued).
- [ ] **cert-manager internals** — Issuer vs ClusterIssuer, self-signed
  root → CA issuer pattern, renewal, `crds.enabled` gate, why the CA key
  can't live in git.
- [ ] **Trust stores** — `security add-trusted-cert` on macOS, VAULT_CACERT,
  `VAULT_SKIP_VERIFY` escape hatch, when each is appropriate.

## Vault

- [ ] **Seal/unseal model** — Shamir shares, why pods restart sealed, auto-
  unseal options (cloud KMS, Transit) we didn't implement.
- [ ] **Auth methods deep-dive** — kubernetes auth JWT validation flow
  (what Vault checks: namespace, SA name, bound claims), vs AppRole we
  removed, vs tokens.
- [ ] **Policies & TTLs** — our `apps-workloads` policy is path-scoped;
  token TTLs/renewal not yet tuned. Try `vault token lookup` on a workload
  token.
- [ ] **Audit devices** — Vault can log every request; not enabled. Worth
  enabling for the "who read what" story.
- [ ] **The webhook itself** — how `vault-env` works (init container drops
  binary → wraps command → fetches → execs → flushes token). Compare with
  sidecar injectors and CSI drivers we evaluated.

## Argo CD

- [ ] **ApplicationSet generators** — git files vs directories, template
  vs templatePatch (our conditional-sources trick), multi-source `$values`.
- [ ] **AppProject as guardrail** — why `namespaceResourceWhitelist` exists,
  what breaks without it (we hit it with Secret + Ingress).
- [ ] **Sync mechanics** — automated prune/selfHeal, OnDelete vs
  RollingUpdate, why selfHeal reverted our kubectl patch, sync waves.
- [ ] **Repo credentials** — how Argo authenticates to git (deploy keys vs
github app), why the OCI chart 403'd.

## Kubernetes / k3d

- [ ] **k3s bundled components** — Traefik, servicelb (klipper), local-path
  provisioner, CoreDNS — what k3s gives you vs what we added.
- [ ] **flannel + docker networks** — why pod CIDRs collide across our two
  clusters, why only node-IP service access works, the `docker network
  connect` bridging hack and its limits.
- [ ] **Admission webhooks** — what a mutating webhook actually is
  (vault-secrets-webhook, cert-manager webhook), failurePolicy, why
  webhook health gates pod creation.
- [ ] **RBAC walkthrough** — who can `kubectl exec`, read Secrets, apply
  ClusterIssuers. Our setup is wide open (admin kubeconfig); note where
  real clusters differ.

## GitOps / process

- [ ] **GitOps maturity model** — where this repo sits (push-based, app-of-
  apps, PR-gated) vs pull-based (Flux), and what "enterprise GitOps" adds.
- [ ] **Secret lifecycle in GitOps** — the pattern we landed on (pointers
  in git, values in Vault, keys in password manager) vs sealed-secrets/
  SOPS alternatives we skipped.
