# Architecture

`DESIGN.md` at the repo root holds the full design rationale with evidence
(deep-dives into `dnpm-dip/deployment`'s compose stack and image
entrypoints, plus the `authup/helm` and `PrivateAIM/helm` chart
precedents). This file lists the operational invariants an agent must not
break when editing templates or values.

## Load-bearing rules

1. **Container ports are fixed, not values.** The portal entrypoint
   force-exports `HOST=0.0.0.0` / `PORT=3000`; the api-gateway image
   defaults `HTTP_PORT=9000` and its own `HEALTHCHECK` hardcodes
   `127.0.0.1:9000`. The chart surfaces Service ports only; `containerPort`
   is a template literal (`9000` for the backend).
2. **The backend is a single replica against a ReadWriteOnce volume, by
   design, not by omission.** `/dnpm_data` holds the node's records, logs
   and the HGNC gene set. `backend.replicaCount` exists and defaults to 1,
   but `validations.yaml` hard-fails on anything above it - a named failure
   ("keeps records on a ReadWriteOnce volume") beats a silent
   scheduling deadlock or split-brain. `strategy: Recreate` is hardcoded in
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
   entrypoint passes their paths unconditionally
   (`-Dconfig.file`/`-Dlogger.file`/`-Ddnpm.dip.config.file`):
   `config.xml`, `production.conf`, `logback.xml`. `backend/configmap-config.yaml`
   generates all three with a bounded set of structured knobs (only the
   connector block of `config.xml` is modelled); everything else is a
   shipped default plus a raw override (`backend.configFiles.*`) plus
   `backend.existingConfigMap`. Never mirror the application's full config
   schema in templates - Authelia's 714-line configMap treadmill is the
   cautionary tale `DESIGN.md` cites.
5. **`backend.config` (literal env vars) is a distinct escape hatch from
   `backend.configFiles` (raw file content).** `dnpm.backend.configEnv` in
   `_backend-env.tpl` fails the render if a `backend.config` key collides
   with any first-class env name it emits (including the secret-backed
   `AUTHUP_URL` / `APPLICATION_SECRET`), via a `$reservedGuidance` dict that
   must stay in sync with every emission above it - a duplicate map key is
   YAML last-key-wins, which would otherwise let a collision silently
   shadow a derived value (the broker-mismatch / dead-login failure class
   this chart fails loudly on everywhere else).
6. **`AUTHUP_URL` carries its credential inline via Kubernetes `$(VAR)`
   composition, and the ordering is load-bearing.** compose passes
   `AUTHUP_URL=client://system:${SECRET}@http://authup:3000` as one env; the
   chart reproduces this with `DNPM_AUTHUP_CLIENT_SECRET` (a
   `secretKeyRef`) placed **immediately before** `AUTHUP_URL` in the
   container's `env:` list in `dnpm.backend.secretEnv`
   (`_backend-env.tpl`). Kubernetes only expands a `$(VAR)` reference when
   `VAR` is defined **earlier** in the same list - reordering these two
   entries silently ships the literal string `$(DNPM_AUTHUP_CLIENT_SECRET)`
   as the password instead of expanding it. This is also why the
   credential never reaches the env ConfigMap: `dnpm.backend.secretEnv` is
   rendered directly into the Deployment's `env:`, never into
   `backend/configmap-env.yaml`.
7. **Secrets never render as pod env literals or into a ConfigMap.** The
   chart-owned shared auth Secret (`secret.yaml`, name from
   `dnpm.auth.secretName`) carries the Authup admin password, the Authup
   system client secret and the Play `APPLICATION_SECRET`, resolved
   together in one template so a fresh install cannot diverge across keys
   (`dnpm.secret.rawValue` in `_secrets.tpl`: explicit value → existing
   Secret via `lookup` → generated random, `helm.sh/resource-policy: keep`).
   `lookup` is inert under `helm template` / ArgoCD-style renders - GitOps
   users must set explicit values or `auth.existingSecret`.
8. **This chart owns the shared auth Secret; the Authup subchart consumes
   it, never the other way around.** Reconstructing Authup's own
   self-generated Secret name would require duplicating Authup's fullname
   and truncation rules. Instead `authup.auth.existingSecret` points at the
   Secret this chart renders (`global.dnpm.auth.secretName`, both sides
   resolved and compared in `validations.yaml` so a mismatch fails at
   render instead of at login).
9. **Cross-chart data can only travel through `global.dnpm.*`.** Helm
   shares `global` values with a subchart's own render context; nothing
   else crosses the boundary. The parent's `values.yaml` pre-wires the
   Authup dependency with tpl-rendered expressions
   (`authup.server.publicUrl`, `authup.server.trustedOrigins`,
   `authup.server.ingress.hostname`) evaluated **in the subchart's own
   context**, so an operator sets `global.dnpm.hostname` once. This
   requires `authup/helm` >= 0.2.2 (0.2.0/0.2.1 shipped a closed
   `global` schema that rejected the extra `dnpm` key outright).
10. **URL values must carry a scheme, asserted twice.** `validations.yaml`
    force-evaluates `dnpm.apiUrl` / `dnpm.portalUrl` /
    `dnpm.authup.publicUrl` on every render (via `dnpm.assertUrlScheme` in
    `_urls.tpl`) so a scheme-less `backend.publicUrl`, `portal.publicUrl` or
    `externalAuthup.url` fails immediately, not only once some other
    template first happens to consume the derived URL.
11. **Selectors are immutable and minimal.** `dnpm.matchLabels` emits only
    name + instance (+ component). `commonLabels` / `podLabels` must never
    leak into a selector. `app.kubernetes.io/component` (`backend`,
    `portal`, `broker-proxy`, `polling`) separates each workload's objects
    within one release.
12. **Component fullnames truncate the base BEFORE suffixing**
    (`dnpm.backend.fullname` etc. in `_helpers.tpl`: `trunc 52` then
    `-backend` / `-portal` / `-broker-proxy` / `-polling`), so a long
    release name cannot collapse every resource onto one identical name.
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
  else, which is what turns value typos into install-time errors. When
  adding a new map value that users extend, add the annotation or the
  schema will silently forbid its use once `values.schema.json` is
  generated.
- Cross-field rules the JSON schema cannot express live in
  `templates/validations.yaml` (render-nothing fail-fast guards), grouped
  by topic with a `{{/* -- Heading -- */}}` comment. When a value moves,
  add a tripwire there that names the new location.
- **Values-coverage audit**: every `.Values.*` path referenced by any
  template must resolve in `values.yaml`
  (`scripts/check-values-coverage.py`, run by `make lint-values-coverage`
  and CI). Strict schema + a missing key = a silently unusable feature.
