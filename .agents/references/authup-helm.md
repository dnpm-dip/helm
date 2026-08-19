# authup/helm

Repo: https://github.com/authup/helm. Local checkout: `/opt/projects/authup/helm`
- READ-ONLY sibling: this chart's skeleton, helper shapes and the Authup
subchart wiring are ported from it, but it is never edited from here. Also a
live subchart DEPENDENCY of this chart (`Chart.yaml`'s `dependencies:`),
pinned `oci://ghcr.io/authup/helm` version `0.2.2`, UNCONDITIONALLY (no
`condition:` at all: Authup is required, not optional, matching
`PrivateAIM/helm`'s `flame-hub`, whose own `authup` dependency carries no
`condition:` either).
This chart's own `.agents/*.md` docs are themselves modeled on `authup/helm`'s
(see that repo's `AGENTS.md` / `.agents/*.md`), since `DESIGN.md`'s own goal
#6 is "solo-maintainable repo, identical to `authup/helm`."

## Why `>= 0.2.2` specifically

Confirmed by extracting `charts/dnpm-dip/charts/authup-0.2.2.tgz` and reading
its `values.schema.json`: the `global` node has `"additionalProperties": true`
in 0.2.2. `authup/helm`'s own `AGENTS.md`/architecture notes (and this
chart's `DESIGN.md` §3.5) record that 0.2.0 and 0.2.1 shipped `global` as
`additionalProperties: false`, which rejects the extra `global.dnpm` key
outright and aborts the render on every install, since Authup is an
unconditional dependency and always renders. Without `global.dnpm.*`, this
chart has no channel at all to hand its hostname down into the subchart's
own `publicUrl`/`trustedOrigins`/`ingress.hostname` (Helm only shares
`global` values with a subchart's own render context - nothing else crosses
the boundary). Re-verify this schema fact if the pinned version is ever
bumped past 0.2.2.

## The permanent root-schema constraint: no `enabled` key, ever

Also confirmed by reading the extracted 0.2.2 `values.schema.json` directly:
the chart's ROOT node is `"additionalProperties": false` and its
`properties` object has NO `enabled` key at all (unlike `global`, this was
NOT reopened in 0.2.2). Before this chart made the dependency unconditional,
`Chart.yaml`'s `condition: authup.enabled` needed an `authup.enabled` key to
exist in the merged values for the condition to be evaluable, but merging
one in would validate it against Authup's OWN root schema (which subchart
values are validated against once the subchart actually renders) and fail
immediately with "Additional property enabled is not allowed". This chart's
former workaround: `values.yaml`'s `authup:` block deliberately never
declared an `enabled:` key at all, and read it back out (for the
conditional-era `_authup.tpl`'s and `validations.yaml`'s own "is Authup
enabled" checks) through a `dnpm.authup.enabled` helper using
`index .Values.authup "enabled"` rather than a literal dotted reference, to
avoid a values-coverage false positive for a key `values.yaml` intentionally
never defaulted.

That whole workaround (the helper, the "never declare enabled" comment, the
condition itself) is now REMOVED: `Chart.yaml` carries no `condition:` any
more, so there is nothing left to consume an `authup.enabled` key even if
one existed. The underlying schema fact does not go away, though, and still
constrains any FUTURE attempt to reintroduce a toggle: Authup's root schema
still forbids an `enabled` property, so an explicit
`--set authup.enabled=<anything>` (true or false) still fails - now with no
`condition:` to strip the key first, it simply merges into the values passed
to the subchart and Authup's own schema validation rejects it the moment the
subchart renders, which is unconditionally. A future toggle would need to
either live under a chart-owned key this chart's OWN schema can validate
(never passed into `authup:` at all), or wait for a future Authup release
that reopens its root schema.

## What was ported into this chart, and what changed

| `authup/helm` piece | This chart's counterpart | What changed |
|---|---|---|
| `templates/_helpers.tpl` (`authup.name`, `.fullname`, `.labels`, `.matchLabels`, `.images.image`, `.images.pullSecrets`, `.podAntiAffinity`, `.securityContext`, `.storageClass`) | `templates/_helpers.tpl` (`dnpm.*` prefix) | `dnpm.affinity` replaces `authup.podAntiAffinity` (same signature shape); `dnpm.podSecurityContext` / `dnpm.containerSecurityContext` are two separate defines instead of authup's one shared `authup.securityContext`, both still taking the raw values map directly (`{{ include "dnpm.podSecurityContext" .Values.backend.podSecurityContext }}`), not a dict |
| `templates/_secrets.tpl` (`authup.secret.rawValue`: lookup-or-generate, `helm.sh/resource-policy: keep`) | `templates/_secrets.tpl` (`dnpm.secret.rawValue`, same signature) | Same lookup-reuse-generate mechanics; consumed by this chart's `secret.yaml` for three keys resolved together in one template (`admin-password`, `system-client-secret`, `application-secret`) instead of authup's own per-secret templates |
| `templates/server/deployment.yaml` | `templates/backend/deployment.yaml` | No workload-level `enabled` toggle (backend always renders); `strategy` hardcoded `Recreate` instead of a value (authup's server is stateless and uses `RollingUpdate`); no default `args:` fallback; `diagnosticMode` is per-component (`backend.diagnosticMode`), not chart-root like authup's single `.Values.diagnosticMode` |
| `templates/server/{service,pdb,networkpolicy}.yaml` | `templates/backend/{service,pdb,networkpolicy}.yaml` | Port `3000` -> `9000`; `networkpolicy.yaml`'s `allowExternal: false` ingress source is `portal` (this chart's analogous consumer), not authup's hardcoded `admin-console` |
| `templates/_server-env.tpl` (`authup.server.configEnv` reserved-key `fail`, `.secretEnv`, `.volumes`/`.volumeMounts`) | `templates/_backend-env.tpl` (`dnpm.backend.configEnv`/`.secretEnv`/`.volumes`/`.volumeMounts`) | Same reserved-key collision-guard pattern (a `backend.config` entry that collides with a first-class env name fails the render), but a `$reservedGuidance` DICT keyed by env name with a per-key message, not authup's flat `$reserved` LIST with one shared message |
| `values.yaml`'s `server:` chrome block (image, resources, probes, securityContext, nodeSelector, tolerations, affinity, topologySpreadConstraints, priorityClassName, podLabels, podAnnotations, extra*, initContainers, sidecars, lifecycleHooks, hostAliases, terminationGracePeriodSeconds, command, args, service, pdb, networkPolicy) | `values.yaml`'s `backend:` block | Ported near-verbatim (including the literal `resources` numbers) minus `autoscaling` (never valid for a single-replica RWO workload), `revisionHistoryLimit`, `updateStrategy`, `schedulerName`, `metrics.serviceMonitor` |
| `authup.securityContext` defaults (`runAsUser: 0`, `runAsNonRoot: false` - the authup image needs to run as root for a writable npm cache) | `backend` / `portal` / `polling` / `brokerProxy` `.containerSecurityContext` | Copied, posture and reason both: all four images this chart runs are root images (`docker run --rm --entrypoint id <image>` prints `uid=0` for api-gateway, portal, http-polling-module and `nginx:1.31-alpine`), and `runAsNonRoot: true` without a `runAsUser` makes the kubelet refuse to start the container at all. An earlier revision shipped `runAsNonRoot: true` (plus `runAsUser: 101` on the nginx proxy, which dies with `mkdir() "/var/cache/nginx/client_temp" failed`) and could not start any workload. `readOnlyRootFilesystem: false` still awaits `DESIGN.md` open item #3 |
| `templates/validations.yaml` (render-nothing `fail` guards) | `templates/validations.yaml` | Same shape; this chart's guards are DNPM-specific (site identity, connector topology, single-replica backend) plus one authup/helm has no equivalent for at all: comparing `global.dnpm.auth.secretName` against `authup.auth.existingSecret` (see below) |

## Cross-chart wiring this chart depends on being tpl-rendered

Values under this chart's `authup:` key render INSIDE the Authup subchart's
own template context via Helm's normal subchart mechanism - this chart
cannot call `authup.*` named templates itself, only set values that
`authup/helm`'s own templates then consume. Two facts about how `authup/helm`
consumes those values matter whenever `authup:` wiring in `values.yaml`
changes:

- Every name-ish value in `authup/helm` (`existingSecret`, ingress
  `hostname`, `trustedOrigins` entries) is itself `tpl`-rendered by
  `authup/helm`'s own templates, so this chart can hand it a live Go
  template string (`'{{ .Values.global.dnpm.hostname }}'`) instead of a
  concrete value - evaluated a second time, in the SUBCHART's own context,
  where `.Values` resolves against Authup's merged values (which include the
  shared `global`). This is what makes `authup.server.publicUrl`,
  `authup.server.trustedOrigins` and `authup.server.ingress.hostname` in
  this chart's own `values.yaml` work at all.
- The server Service is named `<release>-authup-server` on port `3000`
  (verified: `authup/helm`'s `templates/server/service.yaml` names it via
  `authup.server.fullname`, which is `authup.fullname` + `-server`, and
  `authup.fullname` resolves to `<release>-authup` when the chart name
  `authup` is not already contained in the release name - the common case).
  A parent chart cannot query a subchart's rendered resource names, so
  `_authup.tpl` REPRODUCES `authup.fullname` / `authup.server.fullname`
  instead (`dnpm.authup.fullname`, `dnpm.authup.server.fullname`): a
  `fullnameOverride` wins outright, otherwise the release name gets the
  `-authup` segment unless it already contains the chart name, truncating at
  63 and then at 52 before the `-server` suffix. The port comes from
  `authup.server.service.ports.http` (Helm coalesces the subchart's own
  defaults into `.Values.authup` in the parent, so `dig` sees 3000 without
  this chart declaring it). Verified by rendering both charts and comparing
  the Service name against the composed URL for a long release name, a
  release name containing "authup", `nameOverride`, `fullnameOverride` and a
  non-default port. Re-verify this if the pinned Authup version bumps: it is
  a copy of someone else's naming rules, and only a render comparison catches
  a drift.

## authup/helm secret-key defaults this chart's `auth.secretKeys` must match

`authup/helm`'s own `auth.secretKeys.systemClientSecretKey` defaults to
`"system-client-secret"` - the same literal this chart's
`auth.secretKeys.systemClientSecretKey` defaults to, so the two agree
without either side setting `authup.auth.secretKeys` explicitly.
`validations.yaml` still compares the resolved Secret NAME
(`global.dnpm.auth.secretName` vs. `authup.auth.existingSecret`) AND the
resolved KEY (`auth.secretKeys.systemClientSecretKey` vs.
`authup.auth.secretKeys.systemClientSecretKey`, only when the latter is
explicitly set) at render time, in case an operator diverges one side
without the other - see `architecture.md` rule 8.

## Why the parent's `authup:` schema subtree must stay open at every level

Helm merges the Authup subchart's own default `values.yaml` into
`.Values.authup` before validating the merged result against THIS chart's
generated `values.schema.json` (not just against Authup's own schema). A
strict, closed schema node anywhere under `authup:` therefore rejects every
key Authup itself defaults that this chart's own `values.yaml` does not
happen to name explicitly (`authup.server.trustProxy`, `.provisioning`,
`.customStartupProbe`, ingress `.extraHosts`/`.tls`/..., and so on for
`authup.adminConsole` and `authup.auth` too). `# @schema
additionalProperties: true` does NOT propagate recursively (`dadav/helm-schema`
infers a fresh, closed object at each nesting level from this chart's own
partial `authup:` defaults), so the annotation has to be repeated at every
level this chart's `values.yaml` sets a default under `authup:`. This is a
permanent property of how the schema generator infers nested objects from a
subchart's merged defaults, not a one-time bug: any FUTURE nested object
added under `authup:` in this chart's `values.yaml` (a new key under
`authup.server`, or a new subchart dependency wired the same way) needs the
same annotation added alongside it, followed by a `make schema` regeneration
to confirm the specific `--set` it's meant to allow still parses. Commit
`b61b0bb` applied it at every level this chart currently sets a default
under (`authup.adminConsole`, `authup.auth`, `authup.server`,
`authup.server.ingress`, `authup.server.ingress.annotations`); see
`architecture.md`'s "Values conventions" for the same fact from the parent
chart's side.
