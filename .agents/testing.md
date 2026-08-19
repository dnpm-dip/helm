# Testing

No unit-test framework (cohort norm: neither `authup/helm` nor `authelia`'s
chart repo ship one). The safety net is layered rendering plus a kind
install matrix, exactly as `authup/helm` does.

## Layers

| Layer | Command | What it catches |
|---|---|---|
| helm lint + ct lint | `make lint` | schema violations, yamllint, Chart.yaml shape |
| Render matrix | `make template` | template errors across every `ci/*-values.yaml` |
| Values coverage | `make lint-values-coverage` | `.Values.*` paths missing from `values.yaml` (strict-schema dead features) |
| Drift gates (CI) | `make docs` / `make schema` + `git status --porcelain` | uncommitted regenerations of `README.md` / `values.schema.json` |
| ct install (CI) | kind cluster, one install per `ci/*-values.yaml` | real boot: PVC provisioning, probes, Authup subchart bootstrap |

`make test` runs lint + template + coverage locally, mirroring
`.github/workflows/lint-test.yaml`'s `lint` job. `make lint` and
`make template` both depend on `make deps` (`helm dependency update
charts/dnpm-dip`, fetching the Authup subchart) - run it once after cloning
or whenever `Chart.yaml`'s dependency pin changes.

## Rendering permutations by hand

```bash
BASE="--set site.id=UKT --set site.name=Tuebingen"     # required on every render

helm template test charts/dnpm-dip $BASE --set brokerProxy.enabled=false --set backend.connector.broker.baseUrl=http://broker.invalid   # defaults (Authup subchart, built-in postgres)
helm template test charts/dnpm-dip $BASE --set brokerProxy.enabled=false --set backend.connector.broker.baseUrl=http://broker.invalid \
  --set global.dnpm.hostname=dnpm.example.org --set global.dnpm.tls=true
helm template test charts/dnpm-dip $BASE --set backend.connector.type=peer2peer \
  --set 'backend.connector.peers[0].id=OTHER' --set 'backend.connector.peers[0].name=Other' \
  --set 'backend.connector.peers[0].baseUrl=https://other.example.org'
```

`backend.connector.type` defaults to `broker` and `brokerProxy.enabled`
defaults to `true`, which needs a client certificate
(`brokerProxy.tls.existingSecret` or `clientCert`/`clientKey`/`caChain`);
the first two commands above set `brokerProxy.enabled=false` with an
explicit `backend.connector.broker.baseUrl` to skip that requirement for a
quick render (see `charts/dnpm-dip/ci/default-values.yaml` for the same
pattern). The third command switches to `connector.type=peer2peer`, which
does not need the broker proxy at all.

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
helm template t charts/dnpm-dip $BASE --set brokerProxy.enabled=false --set backend.connector.broker.baseUrl=http://broker.invalid \
  --set backend.replicaCount=2                                                  # single-replica invariant
helm template t charts/dnpm-dip $BASE --set brokerProxy.enabled=false --set backend.connector.broker.baseUrl=http://broker.invalid \
  --set backend.persistence.enabled=false                                       # ephemeral data without opt-in
helm template t charts/dnpm-dip $BASE --set authup.enabled=false                 # no IdP (needs externalAuthup.url)
helm template t charts/dnpm-dip $BASE --set brokerProxy.enabled=false --set backend.connector.broker.baseUrl=http://broker.invalid \
  --set authup.enabled=false --set externalAuthup.url=https://idp.example.org   # positive control: must NOT fail
helm template t charts/dnpm-dip $BASE --set auth.existingSecret=x --set authup.auth.existingSecret=y   # mismatched shared Secret name
helm template t charts/dnpm-dip $BASE --set backend.connector.type=peer2peer     # empty peers list
helm template t charts/dnpm-dip $BASE --set backend.config.LOCAL_SITE=HACKED     # backend.config collision with a first-class env
helm template t charts/dnpm-dip $BASE --set backend.connector.type=peer2peer \
  --set 'backend.connector.peers[0].id=P' --set 'backend.connector.peers[0].name=P' \
  --set 'backend.connector.peers[0].baseUrl=http://p.invalid'                     # broker proxy on (the default) without a certificate, in ANY topology
helm template t charts/dnpm-dip $BASE --set brokerProxy.tls.clientCert=x          # partial certificate material (clientKey/caChain missing)
helm template t charts/dnpm-dip $BASE --set brokerProxy.enabled=false --set backend.connector.broker.baseUrl=http://broker.invalid \
  --set global.dnpm.hostname=d.example.org --set backend.route.enabled=true \
  --set 'backend.route.matches=null'                                              # Gateway API catch-all trap
helm template t charts/dnpm-dip $BASE --set brokerProxy.enabled=false --set backend.connector.broker.baseUrl=http://broker.invalid \
  --set global.dnpm.hostname=d.example.org --set global.dnpm.tls=true \
  --set backend.ingress.enabled=true --set backend.peer2peer.exposure=public --set backend.etl.exposure=public \
  --set authup.server.ingress.enabled=true                                        # TLS on this chart's routes, plaintext /auth
helm template a-release-name-just-past-the-length-guard-thresh charts/dnpm-dip $BASE \
  --set brokerProxy.enabled=false --set backend.connector.broker.baseUrl=http://broker.invalid   # derived Authup Service name would be wrong (46-53 char window: Helm itself rejects release names over 53)
```

Every line fails for the reason named in its own comment, except the one
marked "positive control", which must render cleanly (it proves the "no
IdP" guard above it does not false-positive once `externalAuthup.url` is
actually set) - none of them hit an unrelated guard or a schema error first
(the scheme-less-URL and config-collision lines fail inside
`portal/deployment.yaml` and `backend/deployment.yaml` respectively, and the
partial-certificate line inside `broker-proxy/secret.yaml`, not
`validations.yaml` itself; every other failing line fails inside
`validations.yaml`). Do not add a positive `--set authup.enabled=true` to
any of them: it is redundant (omitting the key already means "enabled", see
`architecture.md` rule 9) and, on an older `authup/helm` pin than the one
this chart requires, would reintroduce the schema conflict rule 9
describes.

The generated `values.schema.json` must keep catching typos
(`--set backend.replicaCountt=3` fails) while free-form maps stay open
(`--set backend.config.X=y`, `--set backend.resources.limits.cpu=1`,
`--set authup.server.replicaCount=1` all succeed).

## The credential path needs its own verification, not just a render

`dnpm.backend.secretEnv` (`_backend-env.tpl`) composes `AUTHUP_URL` with a
`$(DNPM_AUTHUP_CLIENT_SECRET)` reference (see `architecture.md` rule 6). A
passing `helm template` is not sufficient proof the composition is correct
- always additionally check, against the real rendered Deployment:

```bash
helm template test charts/dnpm-dip $BASE --set brokerProxy.enabled=false \
  --set backend.connector.broker.baseUrl=http://broker.invalid \
  --show-only templates/backend/deployment.yaml \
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

## kind install specifics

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
