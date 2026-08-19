# authup/helm

Repo: https://github.com/authup/helm. Local checkout:
`/opt/projects/authup/helm` - READ-ONLY sibling: this chart's skeleton,
helper shapes and the Authup subchart wiring are ported from it, but it is
never edited from here. Pinned dependency version `0.2.2` (`Chart.yaml`).
This chart's own `.agents/*.md` docs are themselves modeled on
`authup/helm`'s (see that repo's `AGENTS.md` / `.agents/*.md`), since
`DESIGN.md`'s own goal #6 is "solo-maintainable repo, identical to
`authup/helm`."

## What was ported into this chart, and what changed

| `authup/helm` piece | This chart's counterpart | What changed |
|---|---|---|
| `templates/_helpers.tpl` (`authup.name`, `.fullname`, `.labels`, `.matchLabels`, `.images.image`, `.images.pullSecrets`, `.podAntiAffinity`, `.securityContext`, `.storageClass`) | `templates/_helpers.tpl` (`dnpm.*` prefix) | `dnpm.affinity` replaces `authup.podAntiAffinity` (same signature shape); `dnpm.podSecurityContext` / `dnpm.containerSecurityContext` are two separate defines instead of authup's one shared `authup.securityContext` - both still take the raw context-free values map directly (`{{ include "dnpm.podSecurityContext" .Values.backend.podSecurityContext }}`), not a dict |
| `templates/server/deployment.yaml` | `templates/backend/deployment.yaml` | No workload-level `enabled` toggle (backend always renders); `strategy` hardcoded `Recreate` instead of a value; no default `args:` fallback (see `references/dnpm-dip.md`); `diagnosticMode` is per-component (`backend.diagnosticMode`), not chart-root like authup's `.Values.diagnosticMode` |
| `templates/server/{service,pdb,networkpolicy}.yaml` | `templates/backend/{service,pdb,networkpolicy}.yaml` | Port `3000` → `9000`; `networkpolicy.yaml`'s `allowExternal: false` ingress source is `portal` (this chart's analogous consumer), not authup's hardcoded `admin-console` |
| `templates/_server-env.tpl` (`authup.server.configEnv` reserved-key `fail`, `authup.server.secretEnv`, `authup.server.volumes`/`volumeMounts`) | `templates/_backend-env.tpl` (`dnpm.backend.configEnv`/`secretEnv`/`volumes`/`volumeMounts`) | Same reserved-key collision-guard pattern, but a `$reservedGuidance` dict (per-key message) instead of authup's flat `$reserved` list (one shared message) - a review finding on this chart required non-generic messages |
| `values.yaml`'s `server:` chrome block (image, resources, probes, securityContext, nodeSelector, tolerations, affinity, topologySpreadConstraints, priorityClassName, podLabels, podAnnotations, extra*, initContainers, sidecars, lifecycleHooks, hostAliases, terminationGracePeriodSeconds, command, args, service, pdb, networkPolicy) | `values.yaml`'s `backend:` block | Ported verbatim (including the literal `resources` numbers) minus `autoscaling` (never valid for a single-replica RWO workload), `revisionHistoryLimit`, `updateStrategy`, `schedulerName`, `metrics.serviceMonitor` - none of those are in `DESIGN.md` §3.12's per-workload chrome list |
| `authup.securityContext` defaults (`runAsUser: 0`, `runAsNonRoot: false` - the authup image runs as root for a writable npm cache) | `backend.containerSecurityContext` | NOT copied verbatim: `runAsNonRoot: true`, `readOnlyRootFilesystem: false`. The authup numbers are specific to that image's own root requirement; `DESIGN.md` open item #3 explicitly defers the backend's read-only-root-filesystem question to a real kind-cluster verification, so this chart doesn't assert a UID it hasn't checked |

## authup/helm helper signatures this chart calls directly (subchart context)

Values under this chart's `authup:` key are rendered **inside the authup
subchart's own template context** via Helm's normal subchart mechanism -
this chart cannot call `authup.*` named templates itself, only set values
that `authup/helm`'s own templates then consume. The two schema facts that
matter when changing `authup:` wiring in `values.yaml`:

- `authup/helm`'s **root** `values.schema.json` is `additionalProperties:
  false` - an `enabled:` key merged in here (which `Chart.yaml`'s
  `condition: authup.enabled` needs present) fails validation the moment
  Authup actually renders. This chart works around it by never declaring
  `authup.enabled` in `values.yaml` at all (see the long comment on that
  block, and `dnpm.authup.enabled` in `_authup.tpl` reading it via `index`
  rather than dot-notation so the values-coverage script doesn't flag it).
- `authup/helm`'s `global` schema node was closed
  (`additionalProperties: false`) through 0.2.1 and reopened in 0.2.2 -
  this is why `Chart.yaml` pins `>= 0.2.2`: anything older aborts the
  render the instant `global.dnpm.*` reaches the subchart.
- The server Service is named `<release>-authup-server` on port `3000`
  (verified by rendering the subchart, recorded in `dnpm.authup.internalUrl`
  in `_authup.tpl`) - re-verify this if the pinned Authup version bumps.

## authup/helm secret-key defaults this chart's `auth.secretKeys` must match

`authup/helm`'s own `auth.secretKeys.systemClientSecretKey` defaults to
`"system-client-secret"` - the same literal this chart's
`auth.secretKeys.systemClientSecretKey` defaults to, so the two agree
without either side setting `authup.auth.secretKeys` explicitly.
`validations.yaml` still compares them at render time in case an operator
diverges one side without the other (see `architecture.md` rule 8).
