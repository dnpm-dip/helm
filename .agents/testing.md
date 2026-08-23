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
defaults to `true`. A client certificate (`brokerProxy.tls.existingSecret`
or `clientCert`/`clientKey`/`caChain`) is OPTIONAL, not required to render:
with none set the proxy still deploys and starts, just without outbound
mTLS to the broker (see `validations.yaml` "Broker forward proxy" and
`DESIGN.md` 3.8). The first two commands above set `brokerProxy.enabled=false`
with an explicit `backend.connector.broker.baseUrl` anyway, as the simplest
render for a site that is not using the chart's own proxy at all (see
`charts/dnpm-dip/ci/default-values.yaml` for the same pattern) - not because
a bare `helm template test charts/dnpm-dip $BASE` would fail; it renders
fine too. The third command switches to `connector.type=peer2peer`, which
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

## The degraded broker-proxy state is a positive test, not a negative one

`helm template t charts/dnpm-dip $BASE` (no other value set) must SUCCEED:
`brokerProxy.enabled` defaults to `true` and no certificate is configured,
which is the deliberately degraded-but-running state (see `validations.yaml`
"Broker forward proxy" and `DESIGN.md` 3.8). Check the rendered broker-proxy
Deployment has no `certs` volume/volumeMount and the ConfigMap's
`default.conf` has none of `proxy_ssl_certificate`,
`proxy_ssl_certificate_key`, `proxy_ssl_trusted_certificate`:

```bash
helm template t charts/dnpm-dip $BASE --show-only templates/broker-proxy/deployment.yaml | grep -c 'name: certs'   # must print 0
helm template t charts/dnpm-dip $BASE --show-only templates/broker-proxy/configmap.yaml | grep -v '^\s*#' | grep -c 'proxy_ssl_certificate\|proxy_ssl_trusted_certificate'   # must print 0; excludes the explanatory nginx comment left in the degraded branch
```

Setting `brokerProxy.tls.existingSecret`, or all three of
`clientCert`/`clientKey`/`caChain`, must bring both back (and add a
`checksum/secret` annotation on the Deployment when the chart owns the
Secret).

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
helm template t charts/dnpm-dip $BASE --set authup.enabled=false                 # Authup's own closed root schema rejects the key; a schema error, not a validations.yaml guard
helm template t charts/dnpm-dip $BASE --set auth.existingSecret=x --set authup.auth.existingSecret=y   # mismatched shared Secret name
helm template t charts/dnpm-dip $BASE --set backend.connector.type=peer2peer     # empty peers list
helm template t charts/dnpm-dip $BASE --set backend.config.LOCAL_SITE=HACKED     # backend.config collision with a first-class env
helm template t charts/dnpm-dip $BASE --set brokerProxy.tls.clientCert=x          # partial certificate material (clientKey/caChain missing)
helm template t charts/dnpm-dip $BASE --set brokerProxy.enabled=false --set backend.connector.broker.baseUrl=http://broker.invalid \
  --set global.dnpm.hostname=d.example.org --set backend.route.enabled=true \
  --set 'backend.route.matches=null'                                              # Gateway API catch-all trap
helm template t charts/dnpm-dip $BASE --set brokerProxy.enabled=false --set backend.connector.broker.baseUrl=http://broker.invalid \
  --set global.dnpm.hostname=d.example.org --set global.dnpm.tls=true \
  --set backend.ingress.enabled=true --set backend.peer2peer.exposure=public --set backend.etl.exposure=public \
  --set authup.server.ingress.enabled=true                                        # TLS on this chart's routes, plaintext /auth
helm template t charts/dnpm-dip $BASE --set brokerProxy.enabled=false --set backend.connector.broker.baseUrl=http://broker.invalid \
  --set portal.publicUrl=https://portal.example.org                               # portal.publicUrl moved to global.dnpm.portalPublicUrl
helm template t charts/dnpm-dip $BASE --set brokerProxy.enabled=false --set backend.connector.broker.baseUrl=http://broker.invalid \
  --set global.dnpm.hostname=d.example.org --set authup.server.ingress.enabled=true \
  --set portal.ingress.enabled=true --set portal.ingress.hostname=other.example.org  # portal route on a host the derived portal URL does not name
helm template t charts/dnpm-dip $BASE --set brokerProxy.enabled=false --set backend.connector.broker.baseUrl=http://broker.invalid \
  --set namespaceOverride=dnpm-prod                                               # namespaceOverride without a matching authup.namespaceOverride
```

The Authup Service-name cases (a release name over 45 characters, a release
name containing "authup", `authup.nameOverride`, `authup.fullnameOverride`)
are NOT negative tests any more: `_authup.tpl` derives the name from Authup's
own fullname rules instead of refusing them, and the port from
`authup.server.service.ports.http`. Verify them positively instead, by
rendering and comparing STRINGS (not by eye): the Service the subchart emits
(select it by its `helm.sh/chart: authup-*` label, which `nameOverride`
cannot change) must equal the host inside `AUTHUP_URL` and `NUXT_AUTHUP_URL`.

Every line fails for the reason named in its own comment - none of them hit
an unrelated guard or a schema error first, with one deliberate exception:
the `authup.enabled=false` line fails at the values.schema.json validation
layer, before `validations.yaml` or any other template ever renders
(Authup's own root schema is closed and declares no `enabled` property, and
there is no `condition:` left in `Chart.yaml` to consume the key first - see
`architecture.md` rule 9 / `references/authup-helm.md`). Every other failing
line fails inside `validations.yaml`, except the scheme-less-URL and
config-collision lines (`portal/deployment.yaml` and
`backend/deployment.yaml` respectively) and the partial-certificate line
(`broker-proxy/secret.yaml`). Do not add `--set authup.enabled=true` (or any
other value for that key) to any of them expecting it to toggle Authup off
or on: there is nothing left that reads it, and setting it at all only
proves the schema rejection above.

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
  the chart actually installable on kind (small resources; no pre-applied
  fixtures are needed any more now that Authup is always the subchart, not
  an external instance).
- The kind job only runs when `ct list-changed` reports chart changes, so
  docs-only PRs stay fast.
- The install timeout needs to be generous: JVM boot plus catalog loading
  plus a first HGNC fetch happen before the backend's startup probe passes
  (60 x 5s budget, see `architecture.md` rule 3).
- Ingress-dependent paths are covered by `ci/ingress-values.yaml` (one shared
  hostname over TLS, both sub-API guards on their own FQDNs, Authup's `/auth`
  route) and `ci/ingress-split-values.yaml` (the portal on a hostname of its
  own, which is the case where a missing trusted origin used to kill every
  login silently). kind has no ingress controller, so those installs prove
  the objects render and apply, not that a controller honors them - route
  ordering and client-certificate scope stay `DESIGN.md` open item 4. Before
  these files existed, `make template` rendered ONLY `ci/*-values.yaml` and
  none of them enabled an Ingress, so the chart's URL derivation was
  exercised by nothing at all.
