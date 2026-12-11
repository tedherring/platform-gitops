# GitOps workflow

## The loop

```
edit manifests → commit → push → Argo CD detects drift → sync → cluster converges
```

Argo CD polls git every ~3 minutes by default; use the **Refresh** button in
the UI (or `argocd.argoproj.io/refresh=hard` annotation) to force a check.

## Making a change

1. Edit files in the appropriate repo (`apps-gitops` for workloads,
   `platform-gitops` for platform/registrations).
2. Commit and push to `main`.
3. Watch the app go `OutOfSync` → `Synced` in the Argo CD UI.

`selfHeal: true` on all apps means manual `kubectl` edits are reverted
automatically — the cluster always converges to git.

## Adding a new workload

1. Create `apps-gitops/<app-name>/` with manifests (Deployment, Service, etc.).
2. Add `argocd/<app-name>.yaml` in `platform-gitops` — an `Application`
   pointing at the apps repo, path `<app-name>`, destination `kind-apps`.
3. Commit and push both repos. `gitops-root` picks up the new Application
   automatically.

## AppProjects

`argocd/app-project.yaml` defines the `platform` project: it whitelists
allowed source repos, destination clusters/namespaces, and resource kinds.
Apps referencing repos or clusters outside the whitelist are rejected — this
is the guardrail layer.

## Sync options in use

| App | Options | Why |
| --- | ------- | --- |
| `argocd` | `Replace=true` | The vendored install contains the `applicationsets` CRD, whose manifest exceeds kubectl's `last-applied-configuration` annotation limit (256KB). Replace does a full-object update and avoids the patch path entirely. |
| `argocd` | `prune: false` | The install manifest does not contain runtime secrets (`argocd-secret`, repo credentials). Pruning would delete them. |
| `gitops-root`, `hello` | `prune: true`, `selfHeal: true` | Safe: everything they manage is fully described in git. |
