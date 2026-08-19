# Testing

No unit-test framework (cohort norm: neither `authup/helm` nor `authelia`'s
chart repo ship one). The safety net is layered rendering plus a kind
install matrix, exactly as `authup/helm` does.

## Layers

| Layer | Command | What it catches |
|---|---|---|
| helm lint + ct lint | `make lint` | schema violations, yamllint, Chart.yaml shape |
| Render matrix | `make template` | template errors across every `ci/*-values.yaml` (not built yet - see below) |
| Values coverage | `make lint-values-coverage` | `.Values.*` paths missing from `values.yaml` (strict-schema dead features) |
| Drift gates (CI) | `make docs` / `make schema` + `git status --porcelain` | uncommitted regenerations of `README.md` / `values.schema.json` |
| ct install (CI) | kind cluster, one install per `ci/*-values.yaml` | real boot: PVC provisioning, probes, Authup subchart bootstrap |

`make test` runs lint + template + coverage locally, mirroring
`.github/workflows/lint-test.yaml`'s `lint` job.

**`ci/*-values.yaml` does not exist yet.** `make template` and the kind
`ct install` job both depend on it; until that scenario matrix is built
(default node with the Authup subchart + built-in postgres, external Authup
against a fixture, broker proxy + polling, peer2peer connector, a
portal-less/headless node - see `DESIGN.md` §4.2), verify by hand with
explicit `--set` flags instead, as shown below. `ct` itself is also not
installed in every local dev environment - the Makefile's `ct lint` line is
guarded with `|| true` for that case; CI always has it via
`helm/chart-testing-action`.

## Rendering permutations by hand

```bash
BASE="--set site.id=UKT --set site.name=Tuebingen"     # required on every render

helm template test charts/dnpm-dip $BASE                                   # defaults (Authup subchart, built-in postgres)
helm template test charts/dnpm-dip $BASE --set global.dnpm.hostname=dnpm.example.org --set global.dnpm.tls=true
helm template test charts/dnpm-dip $BASE --set backend.connector.type=peer2peer \
  --set 'backend.connector.peers[0].id=OTHER' --set 'backend.connector.peers[0].name=Other' \
  --set 'backend.connector.peers[0].baseUrl=https://other.example.org'
```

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

The generated `values.schema.json` (once `make schema` has been run) must
keep catching typos (`--set backend.replicaCountt=3` fails) while free-form
maps stay open (`--set backend.config.X=y`,
`--set backend.resources.limits.cpu=1` succeed).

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
this and is what `task-8-report.md` under `.superpowers/` used.

## kind install specifics (once `ci/` exists)

- Scenario matrix = `charts/dnpm-dip/ci/*-values.yaml`; each file must make
  the chart actually installable on kind (small resources, explicit
  fixtures for the external-Authup scenario).
- The kind job only runs when `ct list-changed` reports chart changes, so
  docs-only PRs stay fast.
- The install timeout needs to be generous: JVM boot plus catalog loading
  plus a first HGNC fetch happen before the backend's startup probe passes
  (60 x 5s budget, see `architecture.md` rule 3).
