# Testing

No unit-test framework (cohort norm: neither `authup/helm` nor `authelia`'s
chart repo ship one). The safety net is layered rendering plus a kind
install matrix, exactly as `authup/helm` does.

## Layers

| Layer | Command | What it catches |
|---|---|---|
| helm lint + ct lint | `make lint` | schema violations, yamllint, Chart.yaml shape |
| Render matrix | `make template` | template errors across every `ci/*-values.yaml` (directory does not exist yet - see below) |
| Values coverage | `make lint-values-coverage` | `.Values.*` paths missing from `values.yaml` (strict-schema dead features) |
| Drift gates (CI) | `make docs` / `make schema` + `git status --porcelain` | uncommitted regenerations of `README.md` / `values.schema.json` |
| ct install (CI) | kind cluster, one install per `ci/*-values.yaml` | real boot: PVC provisioning, probes, Authup subchart bootstrap |

`make test` runs lint + template + coverage locally, mirroring
`.github/workflows/lint-test.yaml`'s `lint` job. `make lint` and
`make template` both depend on `make deps` (`helm dependency update
charts/dnpm-dip`, fetching the Authup subchart) - run it once after cloning
or whenever `Chart.yaml`'s dependency pin changes.

## Current build status - read before trusting a green `make test`

As of the commit that authored this file, `charts/dnpm-dip/ci/` does not
exist (plan Task 13, not done), so `make template` and CI's kind `ct
install` job both fail outright with no scenario files to iterate. Verify
by hand with explicit `--set` flags instead, as shown below, until that
scenario matrix is built.

Separately, and much more disruptively: **every render that leaves Authup
enabled (the default) currently fails outright**, `helm lint` included, with
`values don't meet the specifications of the schema(s)` /
`Additional property ... is not allowed` errors under nested `authup.*`
objects (`authup.server`, `authup.adminConsole`, `authup.auth`, ingress
sub-keys, and more - the exact list depends on which defaults this chart's
own `values.yaml` happens to set under `authup:`). Verified directly: even
the plainest possible render,
`helm template test charts/dnpm-dip --set site.id=UKT --set site.name=Tuebingen`,
fails this way with no other flags at all. The root cause is real and is in
`values.yaml`, not in the generated schema file or in Docker/tooling:
`# @schema additionalProperties: true` on the top-level `authup:` key does
NOT propagate to the nested objects `dadav/helm-schema` infers from this
chart's own partial `authup:` defaults, so every key `authup/helm` itself
defines but this chart's `values.yaml` does not explicitly set under
`authup.server`/`authup.adminConsole`/etc. becomes a schema violation the
moment Authup's full default values get merged in. See
`architecture.md`'s "Values conventions" and
`.agents/references/authup-helm.md`'s "Known gap" section for the fix
shape (repeating the annotation at each nested level). **The one reliable
way to get a render past this today is `--set authup.enabled=false`**,
since a disabled subchart's values are not validated against its own
schema. Do not assume this gap has been fixed without checking `git log`
for a commit that adds `# @schema additionalProperties: true` under
`authup.server` (and friends) followed by a `make schema` regeneration -
until then, read every `helm lint` / `make lint` / `make test` failure that
mentions `authup.` as this known issue first, before suspecting a
regression in whatever you actually changed.

## Rendering permutations by hand

```bash
BASE="--set site.id=UKT --set site.name=Tuebingen"     # required on every render

helm template test charts/dnpm-dip $BASE                                   # defaults (Authup subchart, built-in postgres)
helm template test charts/dnpm-dip $BASE --set global.dnpm.hostname=dnpm.example.org --set global.dnpm.tls=true
helm template test charts/dnpm-dip $BASE --set backend.connector.type=peer2peer \
  --set 'backend.connector.peers[0].id=OTHER' --set 'backend.connector.peers[0].name=Other' \
  --set 'backend.connector.peers[0].baseUrl=https://other.example.org'
```

Every command above CURRENTLY fails at schema validation before it renders
anything, because none of them set `authup.enabled=false` - see "Current
build status" above. They are still the right shape of check to run once
the schema gap is closed; until then, add `--set authup.enabled=false` to
each while working on anything that does not itself touch Authup wiring, or
expect (and look past) the schema error when working on something that does.

Zsh does not word-split an unquoted `$BASE` the way bash does - use a zsh
array (`BASE=(--set site.id=UKT --set site.name=Tuebingen)` /
`"${BASE[@]}"`) if running these under zsh interactively, or quote/copy the
flags directly.

When verifying env wiring, grep the rendered ConfigMaps/Deployment for
`LOCAL_SITE`, `HATEOAS_HOST`, `CONNECTOR_TYPE`, `HGNC_GENESET_URL`,
`AUTHUP_URL`, and check every `secretKeyRef` points at a Secret the same
render actually creates. `helm template ... --show-only
templates/backend/deployment.yaml` isolates one object.

## Negative tests are part of the contract

`templates/validations.yaml` guards must FAIL these renders; when touching
validations or the values they read, re-run the battery:

```bash
BASE="--set site.id=UKT --set site.name=Tuebingen"

helm template t charts/dnpm-dip                                              # missing site.id/site.name
helm template t charts/dnpm-dip --set site.id=UK:T --set site.name=Tuebingen  # colon in site.id
helm template t charts/dnpm-dip $BASE --set backend.publicUrl=auth.example.com   # scheme-less URL
helm template t charts/dnpm-dip $BASE --set backend.replicaCount=2               # single-replica invariant
helm template t charts/dnpm-dip $BASE --set backend.persistence.enabled=false    # ephemeral data without opt-in
helm template t charts/dnpm-dip $BASE --set authup.enabled=false                 # no IdP (needs externalAuthup.url)
helm template t charts/dnpm-dip $BASE --set authup.enabled=false --set externalAuthup.url=https://idp.example.org
helm template t charts/dnpm-dip $BASE --set auth.existingSecret=x --set authup.auth.existingSecret=y   # mismatched shared Secret name
helm template t charts/dnpm-dip $BASE --set backend.connector.type=peer2peer     # empty peers list
helm template t charts/dnpm-dip $BASE --set backend.config.LOCAL_SITE=HACKED     # backend.config collision with a first-class env
```

Only the two lines that already set `authup.enabled=false` currently fail
for the reason their comment says; every other line in this battery
currently fails first at the schema wall described in "Current build
status" above (an `Additional property ... is not allowed` under some
`authup.*` path), before `validations.yaml` ever gets a chance to run its
own guard. That schema failure is not a false negative for the guard under
test - the command still correctly fails - but it is not proof the guard
itself works either. Until the schema gap is closed, add
`--set authup.enabled=false` to every line above that isn't already
exercising Authup-specific behavior to get a clean read on the guard it's
actually meant to check; do not add a positive `--set authup.enabled=true`
to any of them, since that reintroduces the exact same schema conflict
(see `architecture.md` rule 9).

The generated `values.schema.json` must keep catching typos
(`--set backend.replicaCountt=3` fails) while free-form maps stay open
(`--set backend.config.X=y`, `--set backend.resources.limits.cpu=1`
succeed) - but see "Current build status" above: verifying anything under
`authup.*` against the generated schema currently fails for an unrelated,
already-known reason, so don't read a failure there as a regression in
whatever you're actually testing without first ruling that out.

## The credential path needs its own verification, not just a render

`dnpm.backend.secretEnv` (`_backend-env.tpl`) composes `AUTHUP_URL` with a
`$(DNPM_AUTHUP_CLIENT_SECRET)` reference (see `architecture.md` rule 6). A
passing `helm template` is not sufficient proof the composition is correct
- always additionally check, against the real rendered Deployment:

```bash
helm template test charts/dnpm-dip $BASE --show-only templates/backend/deployment.yaml \
  | grep -n 'name: DNPM_AUTHUP_CLIENT_SECRET\|name: AUTHUP_URL\|\$(DNPM_AUTHUP_CLIENT_SECRET)'
```

`DNPM_AUTHUP_CLIENT_SECRET` must appear at an earlier line number than
`AUTHUP_URL` in the same container's `env:` list, and the `AUTHUP_URL`
value must contain the literal string `$(DNPM_AUTHUP_CLIENT_SECRET)` (not
an already-expanded secret - Helm never expands it; only the kubelet does,
at container start). Also confirm no rendered object anywhere contains a
generated secret value in the clear - decode every `Secret.data` entry from
the same render and grep every other object for it; a one-off Python
snippet using `yaml.safe_load_all` + `base64.b64decode` is fast enough for
this.

## kind install specifics (once `ci/` exists)

- Scenario matrix = `charts/dnpm-dip/ci/*-values.yaml`; each file must make
  the chart actually installable on kind (small resources, explicit
  fixtures for the external-Authup scenario).
- The kind job only runs when `ct list-changed` reports chart changes, so
  docs-only PRs stay fast.
- The install timeout needs to be generous: JVM boot plus catalog loading
  plus a first HGNC fetch happen before the backend's startup probe passes
  (60 x 5s budget, see `architecture.md` rule 3).
- Ingress-dependent paths (the reverse-proxy route table, the peer2peer/ETL
  sub-path exposure modes) have no controller on kind and are covered by
  `make template` instead, per `DESIGN.md` §4.2.
