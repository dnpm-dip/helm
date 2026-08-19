# Architecture

`DESIGN.md` at the repo root holds the full design rationale with evidence
(deep-dives into `dnpm-dip/deployment`'s compose stack and image
entrypoints, plus the `authup/helm` and `PrivateAIM/helm` chart
precedents). This file lists the operational invariants an agent must not
break when editing templates or values; it distills DESIGN.md's "what", not
its "why" - read DESIGN.md before changing any of these.

## Load-bearing rules

1. **Container ports are fixed, not values.** The portal entrypoint
   force-exports `HOST=0.0.0.0` / `PORT=3000` (verified,
   `/opt/projects/dnpm/portal/entrypoint.sh`); the api-gateway image
   defaults `HTTP_PORT=9000` and its own healthcheck targets that same
   port. The chart surfaces Service ports only; `containerPort` is a
   template literal (`9000` for the backend, `3000` for the portal).
2. **The backend is a single replica against a ReadWriteOnce volume, by
   design, not by omission.** `/dnpm_data` holds the node's records, logs
   and the HGNC gene set. `backend.replicaCount` exists and defaults to 1,
   but `validations.yaml` hard-fails on anything above it - a named failure
   ("keeps records on a ReadWriteOnce volume") beats a silent scheduling
   deadlock or split-brain. `strategy: Recreate` is hardcoded in
   `backend/deployment.yaml` (not a value): a rolling update would try to
   schedule the new pod before the old one releases the volume.
   `backend.persistence.enabled=false` (an emptyDir, losing every record on
   restart) requires the explicit opt-in
   `backend.persistence.acknowledgeEphemeral=true`, also enforced in
   `validations.yaml`.
3. **The api-gateway's healthcheck is `GET /peer2peer/status` on port
   9000.** The chart reuses that exact path for startup, readiness and
   liveness probes. The startup probe budget is deliberately generous
   (`failureThreshold: 60`, `periodSeconds: 5`): JVM boot, catalog loading
   and the first HGNC gene-set fetch all happen before the first response.
4. **Three files must exist under `/dnpm_config`**, because the api-gateway
   entrypoint passes their paths unconditionally: `config.xml`,
   `production.conf`, `logback.xml`. `backend/configmap-config.yaml`
   generates all three with a bounded set of structured knobs (only the
   connector block of `config.xml` is modelled); everything else is a
   shipped default plus a raw override (`backend.configFiles.*`) plus
   `backend.existingConfigMap`. Every value interpolated into the
   GENERATED `config.xml`/`logback.xml` bodies (site/peer names, log level,
   the resolved broker URL) goes through `dnpm.xmlEscape` (defined in
   `configmap-config.yaml`; Sprig has no XML escaper, and `&` must be
   replaced before `<`/`>`/`"` or its entities get double-escaped) - raw
   overrides from `backend.configFiles.*` pass through unescaped, since a
   caller supplying whole file content owns its own correctness. Never
   mirror the application's full config schema in templates - Authelia's
   714-line configMap treadmill is the cautionary tale `DESIGN.md` cites.
5. **`backend.config` (literal env vars) is a distinct escape hatch from
   `backend.configFiles` (raw file content) - a name collision between the
   two concepts is a render failure, not a values typo left to fail
   silently.** `dnpm.backend.configEnv` in `_backend-env.tpl` fails the
   render if a `backend.config` key collides with any first-class env name
   it emits (including the secret-backed `AUTHUP_URL` / `APPLICATION_SECRET`,
   which are never emitted through `backend.config` at all), via a
   `$reservedGuidance` dict (key -> a specific "set X instead" message) that
   must stay in sync with every emission above it. A duplicate map key is
   YAML last-key-wins, which would otherwise let `backend.config` silently
   shadow a derived value - the broker-mismatch / dead-login failure class
   this chart fails loudly on everywhere else.
6. **`AUTHUP_URL` carries its credential inline via Kubernetes `$(VAR)`
   composition, and the ordering is load-bearing.** compose passes
   `AUTHUP_URL=client://system:${SECRET}@http://authup:3000` as one env; the
   chart reproduces this with `DNPM_AUTHUP_CLIENT_SECRET` (a
   `secretKeyRef`) placed IMMEDIATELY BEFORE `AUTHUP_URL` in the
   container's `env:` list, both in `dnpm.backend.secretEnv`
   (`_backend-env.tpl`). Kubernetes only expands a `$(VAR)` reference when
   `VAR` is defined EARLIER in the same list - reordering these two entries
   silently ships the literal string `$(DNPM_AUTHUP_CLIENT_SECRET)` as the
   password instead of expanding it. This is also why the credential never
   reaches the env ConfigMap: `dnpm.backend.secretEnv` is rendered directly
   into the Deployment's `env:`, never into `backend/configmap-env.yaml`.
7. **Secrets never render as pod env literals or into a ConfigMap.** The
   chart-owned shared auth Secret (`secret.yaml`, name from
   `dnpm.auth.secretName`) carries the Authup admin password, the Authup
   system client secret and the backend's Play `APPLICATION_SECRET`,
   resolved together in ONE template so a fresh install cannot diverge
   across keys (`dnpm.secret.rawValue` in `_secrets.tpl`: explicit value ->
   existing Secret via `lookup` -> generated random,
   `helm.sh/resource-policy: keep`). `lookup` is inert under
   `helm template` / ArgoCD-style renders - GitOps users must set explicit
   values or `auth.existingSecret`. `auth.applicationSecret` in particular
   is a real fix over compose, not parity: the image's own
   `ENV APPLICATION_SECRET=...` default is a fixed literal string (not
   shell-evaluated), shared by every container that does not override it,
   and compose never overrides it.
8. **This chart owns the shared auth Secret; the Authup subchart consumes
   it, never the other way around, and both the Secret NAME and the KEY
   inside it are cross-checked at render time.** Reconstructing Authup's
   own self-generated Secret name would require duplicating Authup's
   fullname and truncation rules from outside its own chart.
   `authup.auth.existingSecret` instead points at the Secret THIS chart
   renders (`global.dnpm.auth.secretName`). `validations.yaml` resolves
   both sides in one context and fails on a mismatch: the Secret name
   (`dnpm.auth.secretName` vs. `authup.auth.existingSecret`) AND, when
   `authup.auth.secretKeys.systemClientSecretKey` is explicitly set, the key
   name too (`auth.secretKeys.systemClientSecretKey` vs. the subchart's own
   value) - a mismatch on either axis is a dead login at runtime, not a
   render error, unless caught here.
9. **Cross-chart data can only travel through `global.dnpm.*`.** Helm
   shares `global` values with a subchart's own render context; nothing
   else crosses the boundary. The parent's `values.yaml` pre-wires the
   Authup dependency with tpl-rendered expressions
   (`authup.server.publicUrl`, `authup.server.trustedOrigins`,
   `authup.server.ingress.hostname`) evaluated IN THE SUBCHART'S OWN
   context, so an operator sets `global.dnpm.hostname` once. This requires
   `authup/helm` >= 0.2.2 (0.2.0/0.2.1 shipped a closed `global` schema that
   rejected the extra `dnpm` key outright). Separately, Authup's chart ROOT
   schema has no `enabled` property even in 0.2.2 and is
   `additionalProperties: false`, so `values.yaml`'s own `authup:` block
   deliberately never declares an `enabled:` default - see
   `.agents/references/authup-helm.md` for the full mechanism and why an
   explicit `--set authup.enabled=true` still fails.
10. **URL values must carry a scheme, and the guarantee now rests on
    unconditional call sites, not a dedicated guard.** `dnpm.assertUrlScheme`
    (`_urls.tpl`) runs whenever `dnpm.apiUrl` / `dnpm.portalUrl` /
    `dnpm.authup.publicUrl` is evaluated, so a scheme-less `backend.publicUrl`,
    `portal.publicUrl` or `externalAuthup.url` fails the render wherever one
    of those is evaluated. `validations.yaml` used to force all three eagerly
    on every render; that block was deleted (commit `97dc06b`) after
    verifying empirically that it was fully redundant: `NOTES.txt`
    unconditionally evaluates all three at the top of the file, before any of
    its own `{{- if }}` guards, and Helm always evaluates `NOTES.txt` as part
    of a full chart render even when its output is not shown (`helm template
    --show-only <unrelated file>` still evaluates it); `backend/configmap-env.yaml`
    evaluates `dnpm.apiUrl` unconditionally via `HATEOAS_HOST` (the backend is
    never optional); and `portal/configmap-env.yaml` plus
    `portal/deployment.yaml`'s `checksum/env` annotation both evaluate
    `dnpm.apiUrl` and `dnpm.authup.publicUrl` whenever `portal.enabled` (the
    default). **This is fragile, not load-bearing: if a future change makes
    any of these call sites conditional, or removes `NOTES.txt`'s
    unconditional top-of-file evaluation, the scheme assertion silently stops
    firing for whatever URL that call site was the last one still checking
    (`dnpm.portalUrl` in particular has no other unconditional call site once
    `NOTES.txt`'s is gone - `portal/httproute.yaml` only evaluates it when
    `portal.route.enabled`), and a malformed URL reaches a running pod
    instead of failing the render. Anyone removing or conditionalizing one of
    these call sites must add back an explicit, unconditional assertion in
    the same change.**
11. **Selectors are immutable and minimal.** `dnpm.matchLabels` emits only
    name + instance (+ component). `commonLabels` / `podLabels` must never
    leak into a selector. `app.kubernetes.io/component` (`backend`,
    `portal`, `broker-proxy`, `polling`) separates each workload's objects
    within one release.
12. **Component fullnames truncate the base BEFORE suffixing**
    (`dnpm.backend.fullname` etc. in `_helpers.tpl`: `trunc 52` then
    `-backend` / `-portal` / `-broker-proxy` (`trunc 46`) / `-polling`), so a
    long release name cannot collapse every resource onto one identical
    name.
13. **Checksum annotations roll the backend pod on config or secret
    changes**, each guarded by the same condition its source renders
    under: `checksum/env` hashes `dnpm.backend.configEnv`'s content
    directly; `checksum/config` (only when the chart renders
    `backend/configmap-config.yaml`, i.e. `backend.existingConfigMap` is
    empty) and `checksum/secret` (only when the chart renders `secret.yaml`,
    i.e. `auth.existingSecret` is empty) hash the whole rendered template
    file. All three are skipped under `backend.disableRestartOnChanges`.
14. **Every list/map passthrough is tpl-rendered** via
    `dnpm.tplvalues.render`, so an umbrella chart or an operator can inject
    template expressions into any `extraEnvVars`/`extraVolumes`/annotation-
    shaped value - the `PrivateAIM/helm` lesson: their untemplatable
    `existingSecret` forced a hardcoded-names table (see
    `.agents/references/privateaim-helm.md`).
15. **Storage class resolution honors the global default.**
    `dnpm.storageClass` (`_helpers.tpl`) prefers
    `global.defaultStorageClass` over the per-component
    `backend.persistence.storageClass`, matching Authup's own
    `global.defaultStorageClass` key so one value applies to both this
    chart's backend PVC and Authup's built-in PostgreSQL PVC.
16. **`backend.diagnosticMode` is per-workload, not chart-root.** This is a
    deliberate divergence from `authup/helm`, where `diagnosticMode` is a
    single value shared by both of its services. `DESIGN.md` §3.12
    classifies `diagnosticMode` under this chart's per-workload chrome; a
    future portal/broker-proxy/polling addition gets its own
    `<component>.diagnosticMode`, not a shared toggle.

## Values conventions

- bitnami-shaped keys: `fullnameOverride`, `existingSecret` +
  (where applicable) `secretKeys` key-mapping, `extraEnvVars`/
  `extraEnvVarsCM`/`extraEnvVarsSecret`, `extraVolumes`/`extraVolumeMounts`,
  `initContainers`/`sidecars`, `extraDeploy`, `commonLabels`/
  `commonAnnotations`, `diagnosticMode`.
- `values.yaml` is the single documentation source: `# --` comments feed
  helm-docs, `# @schema` blocks feed helm-schema. Every free-form or
  extensible map carries `# @schema additionalProperties: true` (labels,
  annotations, `resources`, `nodeSelector`, `backend.config`, and so on) -
  the generated schema is strict (`additionalProperties: false`) everywhere
  else, which is what turns value typos into install-time errors. This
  annotation does NOT propagate recursively: annotating the top-level
  `authup:` key open does not open `authup.server` or
  `authup.server.ingress` underneath it, so `values.yaml` repeats the
  annotation at every nested level Authup's own values need open
  (`authup.adminConsole`, `authup.auth`, `authup.server`,
  `authup.server.ingress`, `authup.server.ingress.annotations` today) - a
  permanent property of how `dadav/helm-schema` infers nested objects from
  a subchart's merged defaults, not a one-time fix. When adding a new map
  value users extend, or when nesting deeper under an already-open block,
  add the annotation at EVERY level that needs it, and regenerate the
  schema to confirm the specific `--set` you expect to work still parses.
- Cross-field rules the JSON schema cannot express live in
  `templates/validations.yaml` (render-nothing fail-fast guards), grouped
  by topic with a `{{/* -- Heading -- */}}` comment. When a value moves,
  add a tripwire there that names the new location.
- **Values-coverage audit**: every `.Values.*` path referenced by any
  template must resolve in `values.yaml`
  (`scripts/check-values-coverage.py`, run by `make lint-values-coverage`
  and CI). Strict schema + a missing key = a silently unusable feature. The
  audit only matches a literal dotted `.Values.foo.bar` chain - `_authup.tpl`'s
  `dnpm.authup.enabled` helper deliberately reads `authup.enabled` via
  `index .Values.authup "enabled"` instead, both to dodge the schema
  conflict in rule 9 above and to avoid a values-coverage false positive
  for a key `values.yaml` intentionally never defaults.
