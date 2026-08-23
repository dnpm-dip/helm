# DNPM:DIP Helm Chart Repository - Design

Status: draft for review. Distilled from `dnpm-dip/deployment` (the reference
docker-compose deployment, v1.2.1), the image contracts of
`dnpm-dip/api-gateway`, `dnpm-dip/portal` and `dnpm-dip/http-polling-module`,
the repo/chart conventions proven in `authup/helm`, and `PrivateAIM/helm`:
the one production umbrella chart that already embeds Authup, whose
`flame-hub` chart is this design's closest working precedent. Every decision
below cites its evidence.

The chart translates one DNPM:DIP node from compose to Kubernetes. It is not a
re-imagination: the compose file is the specification of what a working node
looks like, and every deviation from it is listed with a reason.

## 1. Goals and constraints

1. **`dnpm-dip/deployment` parity, minus the parts Kubernetes already owns.**
   The compose stack is six services: `backend` (api-gateway), `portal`,
   `authup`, `mysql`, `nginx` (reverse *and* forward proxy) and an optional
   `polling_module`. The chart keeps every workload that carries application
   behavior and dissolves the reverse-proxy half of nginx into Ingress
   resources. The forward-proxy half survives as a pod, because outbound
   client-certificate mTLS has no Kubernetes-native equivalent.
2. **One chart, one node.** `charts/dnpm-dip` installs a complete site: API
   gateway, portal, an optional Authup, and the optional broker/polling
   plumbing. A DNPM:DIP site is deployed as a unit and its components are
   configured almost entirely from each other's URLs, so splitting them across
   charts would export that wiring to the operator.
3. **The backend is stateful; the portal is not.** The api-gateway keeps
   records, logs and the HGNC gene set on `/dnpm_data`
   (`docker-compose.yml`'s `backend-data` volume). It therefore runs as a
   single replica against a RWO PVC with a `Recreate` strategy, and
   `replicaCount > 1` is a hard render failure rather than a silent
   split-brain. The portal is a stateless Nuxt SSR server and scales freely.
4. **Env-first configuration, with a bounded config-file exception.** The
   api-gateway entrypoint hard-wires three file paths inside `$CONFIG_DIR`
   (`production.conf`, `logback.xml`, `config.xml`), so unlike `authup/helm`
   this chart cannot be purely env-driven. The exception is scoped: only the
   connector block of `config.xml` is modelled as structured values; every
   other file is a shipped default plus a raw override plus
   `existingConfigMap`.
5. **Authup is a dependency, not a copy.** `authup/helm` already solves the
   IdP: secrets, database, migrations, ingress, probes. This chart declares an
   unconditional subchart dependency and wires it, rather than re-templating
   an Authup Deployment as compose does. Authup is required, not optional: the
   portal's login flow and the backend's own eager Authup bootstrap both need
   a running instance, and there is no other IdP path this chart supports.
6. **Solo-maintainable repo, identical to `authup/helm`.** release-please owns
   versions, helm-docs and helm-schema generate the README and JSON schema
   under CI drift gates, `ct` lints and installs on kind, hevi publishes to
   `gh-pages` and `oci://ghcr.io/dnpm-dip/helm`, and every step is runnable
   locally through the Makefile.

## 2. Repository layout

```
dnpm-dip/helm
├── charts/dnpm-dip/
│   ├── Chart.yaml               # apiVersion v2, one unconditional dependency (authup)
│   ├── values.yaml              # "# --" helm-docs comments + "# @schema" blocks
│   ├── values.schema.json       # GENERATED (dadav/helm-schema), drift-gated
│   ├── README.md                # GENERATED (helm-docs), drift-gated
│   ├── README.md.gotmpl
│   ├── BREAKING.md              # value-migration ledger for the 0.x line
│   ├── CHANGELOG.md             # release-please owned
│   ├── .helmignore
│   ├── ci/                      # ct install scenario matrix (one install per file)
│   │   ├── default-values.yaml          # authup subchart + built-in postgres
│   │   ├── broker-values.yaml           # forward proxy + polling module
│   │   ├── peer2peer-values.yaml        # connector type peer2peer + peer list
│   │   └── headless-values.yaml         # portal.enabled=false (API-only node)
│   └── templates/
│       ├── _helpers.tpl         # names, labels, images, tplvalues, affinity, securityContext
│       ├── _secrets.tpl         # lookup-or-generate + existingSecret resolution
│       ├── _urls.tpl            # baseUrl / route derivation + post-render scheme asserts
│       ├── _ingress.tpl         # shared Ingress + HTTPRoute renderers
│       ├── _backend-env.tpl     # configEnv map + secretEnv list + shared volumes
│       ├── _portal-env.tpl      # portal configEnv map
│       ├── _authup.tpl          # Authup subchart service/secret coordinates
│       ├── validations.yaml     # render-nothing fail-fast guards
│       ├── serviceaccount.yaml
│       ├── extra-list.yaml      # extraDeploy passthrough
│       ├── NOTES.txt
│       ├── backend/             # api-gateway: deployment, service, pvc, secret,
│       │                        # configmap-env, configmap-config, ingress,
│       │                        # ingress-peer2peer, ingress-etl, httproute,
│       │                        # pdb, networkpolicy
│       ├── portal/              # deployment, service, configmap-env, ingress,
│       │                        # httproute, hpa, pdb, networkpolicy
│       ├── broker-proxy/        # nginx forward proxy: deployment, service,
│       │                        # configmap, secret
│       └── polling/             # HttpPollingModule: deployment, configmap
├── .github/
│   ├── configs/{ct.yaml, lintconf.yaml}
│   └── workflows/{lint-test.yaml, release.yaml}
├── release-please-config.json + .release-please-manifest.json
├── renovate.json
├── Makefile                     # docs / schema / lint / template / coverage == CI
├── scripts/check-values-coverage.py
├── AGENTS.md + CLAUDE.md + .agents/*.md   # incl. references/{dnpm-dip,authup-helm,privateaim-helm}.md
├── CONTRIBUTING.md
├── LICENSE                      # MIT, matching the dnpm-dip org's images
└── README.md
```

Single chart today; the `charts/` layout is what `ct`, chart-releaser/hevi,
helm-docs and renovate assume, and it leaves room for a future
`charts/central-data-node` (the CCDN/MVH reporting service, which has its own
deployment repo and is a single JVM workload).

## 3. Chart architecture

### 3.1 Workloads

| Template dir | Workload | Image | Port | Kind |
|---|---|---|---|---|
| `backend/` | API gateway | `ghcr.io/dnpm-dip/api-gateway` | 9000 | Deployment, 1 replica, `Recreate`, PVC |
| `portal/` | Portal (Nuxt SSR) | `ghcr.io/dnpm-dip/portal` | 3000 | Deployment, N replicas, HPA |
| `broker-proxy/` | Forward proxy | `nginx` | 9010 (+ intake) | Deployment, optional |
| `polling/` | HttpPollingModule | `ghcr.io/dnpm-dip/http-polling-module` | n/a | Deployment, optional |
| (dependency) | Authup server-core | `authup/authup` | 3000 | `authup/helm`, conditional |

Per-component template directories with near-duplicate deployment skeletons,
as in `authup/helm`: the DRY role-loop is a known dead end (authentik built and
reverted it, PR #163).

**Container ports are fixed, not values.** The portal entrypoint force-exports
`HOST=0.0.0.0` and `PORT=3000`; the api-gateway image defaults `HTTP_PORT=9000`
and its `HEALTHCHECK` hardcodes `127.0.0.1:9000`. The chart surfaces Service
ports only. (`HTTP_PORT` remains overridable through `backend.extraEnvVars` for
anyone who needs it, but the probes follow the value.)

**Probes.** The api-gateway's own healthcheck is
`GET /peer2peer/status` on 9000: the chart reuses that path for readiness and
liveness, with a generous `startupProbe` (JVM boot, catalog loading and the
HGNC gene-set fetch happen before the first response). The portal gets a plain
TCP/HTTP `/` probe.

### 3.2 Naming, labels, multi-release

Vendored bitnami-compatible helpers (`dnpm.fullname`, `dnpm.labels`,
`dnpm.matchLabels`, `dnpm.images.image`, `dnpm.tplvalues.render`). Component
fullnames truncate the base **before** suffixing (`trunc 52` then `-backend` /
`-portal` / `-broker-proxy`), so a long release name cannot collapse every
resource onto one name. Selectors are minimal and immutable: name + instance +
component; `commonLabels`/`podLabels` never leak into a selector.

### 3.3 Config model: env for behavior, files for what the image demands

`entrypoint.sh` of the api-gateway image maps env to JVM system properties:

| Env | Property | Chart source |
|---|---|---|
| `LOCAL_SITE` | `dnpm.dip.site` | `site.id` + `site.name` |
| `HATEOAS_HOST` | `dnpm.dip.rest.api.baseurl` | derived: `<baseUrl>/api` |
| `AUTHUP_URL` | `dnpm.dip.authup.url` | derived, credential injected at runtime (§3.5) |
| `CONNECTOR_TYPE` | `dnpm.dip.connector.type` | `backend.connector.type` |
| `APPLICATION_SECRET` | `play.http.secret.key` | chart-managed Secret (§3.4) |
| `RD_RANDOM_DATA` / `MTB_RANDOM_DATA` | query data generators | `backend.randomData.*`, default `-1` |
| `HTTP_PORT`, `CONFIG_DIR`, `DATA_DIR`, `PID_FILE` | n/a | fixed by the chart |

plus env read by the application itself: `HGNC_GENESET_URL`, `TZ`,
`ACTIVE_FEDERATED_QUERY_USE_CASES`. Extra env set through `backend.config`
fails the render if a key collides with one of the first-class names above
(including the secret-backed `AUTHUP_URL` / `APPLICATION_SECRET`), so a
misconfiguration can never silently shadow a derived value.

Three files must exist under `/dnpm_config`, because the entrypoint passes
their paths unconditionally:

- **`config.xml`**: the only file worth modelling. Values:
  `backend.connector.type` (`broker` | `peer2peer`), `backend.connector.broker.baseUrl`
  (**derived** from the in-chart broker proxy Service when it is enabled),
  `updatePeriodMinutes`, `timeoutSeconds`, and `backend.connector.peers[]`
  (`{id, name, baseUrl}`) for the peer-to-peer topology.
- **`production.conf`**: shipped as the upstream template's content with two
  knobs (`backend.play.maxMemoryBuffer`, `backend.play.allowedHosts`; CORS
  stays as upstream ships it).
- **`logback.xml`**: shipped with the **console appender only**. The compose
  default also writes a rolling file into the data volume, which in Kubernetes
  means logs that no log collector sees and a PVC that fills up. File logging
  becomes `backend.logging.file.enabled`.

Each of the three accepts a raw string override (`backend.config.configXml`,
`.productionConf`, `.logbackXml`) and the whole directory can be replaced with
`backend.existingConfigMap`. Anything beyond that is out of scope: the chart
does not mirror the application's config schema (Authelia's 714-line configMap
treadmill is the cautionary tale).

### 3.4 Secret management

Nothing sensitive is ever rendered as a pod env literal or into a ConfigMap.

- **`APPLICATION_SECRET`** (Play's `http.secret.key`, signs session and CSRF
  cookies) uses lookup-or-generate with `helm.sh/resource-policy: keep`. This
  is a real fix rather than parity: the image's
  `ENV APPLICATION_SECRET="$(head -c 64 /dev/urandom | base64)"` is not shell
  evaluated, so it is a *fixed literal string* shared by every container that
  does not override it, and `docker-compose.yml` never overrides it.
- **The shared auth Secret** (`auth.secretName`, default `<fullname>-auth`)
  carries the Authup admin password and system-client secret with
  lookup-reuse-generate semantics and `helm.sh/resource-policy: keep`. It is
  rendered by this chart and consumed by both the backend (§3.5) and the Authup
  subchart, so neither side has to guess a name the other generated.
- **Broker client certificate, key and CA chain** live in a Secret
  (`brokerProxy.tls.existingSecret`, or inline PEM values that land in a
  chart-managed Secret). The CA chain and the DNPM CA certificate are not
  secret, but keeping them in one object keeps the mount simple.
- The generated-credential caveat from `authup/helm` carries over verbatim:
  `lookup` is inert under `helm template` and ArgoCD, so GitOps users must set
  values explicitly or use `existingSecret`. NOTES and the README say so.

### 3.5 Authup: the required subchart dependency

Authup is not optional. The portal's login flow and the backend's own
`StandaloneAuthupClient` bootstrap (it calls Authup eagerly during Guice
provisioning, before the process can even finish starting - the reason
`backend.waitForAuthup` exists at all) both need a running IdP, and this
chart supports exactly one: the Authup subchart it deploys as part of the
same release. An earlier revision made this conditional (`authup.enabled`
gating `Chart.yaml`'s dependency, with an `externalAuthup.*` escape hatch
pointing at an externally managed instance), but nothing in the chart's own
design ever treated "no Authup" as a real deployment shape: `waitForAuthup`,
the shared credential Secret, and every derived URL all assume Authup is
there. The dependency is now unconditional, matching `PrivateAIM/helm`'s
`flame-hub` precedent, whose own `authup` dependency
(`charts/flame-hub/Chart.yaml`) carries no `condition:` at all:

```yaml
authup:
  adminConsole:
    enabled: false       # the DNPM portal is the console
  auth:
    systemClientEnabled: true
```

**Credentials: this chart owns the Secret, Authup consumes it.** The
alternative (reading the secret the Authup chart generates for itself) would
force this chart to reconstruct the child's generated resource name, which the
child computes with its own fullname and truncation rules. `PrivateAIM/helm`
settled this already: `flame-hub` renders one `flame-hub-auth` Secret with
lookup-reuse-generate and `helm.sh/resource-policy: keep`, and hands it to the
subchart through `authup.auth.existingSecret`. This chart does the same, with
`authup/helm`'s key names (`admin-password`, `system-client-secret`) and the
advantage PrivateAIM lacked: every name-ish value in `authup/helm` is
tpl-rendered, so the wiring reads from `global.dnpm.*` instead of a table of
hardcoded names ("subcharts have their own existingSecret fields that cannot
be templated, unfortunately" is a comment in their values.yaml about the older
standalone chart).

**Injection: the credential rides inside a URL.** compose passes
`AUTHUP_URL=client://system:${AUTHUP_SECRET}@http://authup:3000` (commit
`28c9c4f`, "migrated to client auth"). This is a single env carrying the
credential inline. This is where DNPM:DIP differs from the FLAME consumers, which take a
discrete `CLIENT_SECRET` env and can use a plain `secretKeyRef`. Rather than
render the secret into an env ConfigMap, the chart lets Kubernetes compose the
URL:

```yaml
- name: DNPM_AUTHUP_CLIENT_SECRET
  valueFrom:
    secretKeyRef: { name: <chart-owned secret>, key: system-client-secret }
- name: AUTHUP_URL
  value: "client://system:$(DNPM_AUTHUP_CLIENT_SECRET)@http://<release>-authup-server:3000"
```

`$(VAR)` expansion in `env[].value` is core Kubernetes behavior, so the
credential never leaves the Secret object.

**In-cluster addressing.** `dnpm.authup.internalUrl` composes the Authup
server Service URL, and both halves are DERIVED rather than assumed: the name
by reproducing `authup.fullname` / `authup.server.fullname` faithfully (a
`fullnameOverride` wins outright; otherwise the release name gets an
`-authup` segment unless it already contains the chart name; truncation at 63,
then at 52 before the `-server` suffix), the port from
`authup.server.service.ports.http`. An earlier revision hardcoded
`<release>-authup-server:3000` and had `validations.yaml` REFUSE the four
configurations that hardcoding got wrong (a release name over 45 characters,
one already containing "authup", `authup.nameOverride`,
`authup.fullnameOverride`), telling the operator to rename their release;
the hardcoded port had no guard at all, so `authup.server.service.ports.http`
silently rendered `:3000` into `AUTHUP_URL` and `NUXT_AUTHUP_URL`. Every input
the subchart's own helper reads is in scope in the parent, so refusing bought
nothing that deriving does not. All four configurations now render a Service
name matching what the subchart creates, verified by rendering both and
comparing the strings.

`namespaceOverride` is the one piece of addressing that genuinely cannot
cross: Authup resolves its namespace from its own `namespaceOverride`, and a
parent cannot compute a subchart's values at render time. Setting only this
chart's key used to put its objects in the named namespace and the subchart's
in the release namespace, which leaves the shared auth Secret unreachable from
Authup's pod (`CreateContainerConfigError`) and `AUTHUP_URL` resolving to
nothing. `validations.yaml` now fails on the mismatch, naming both keys.

Cross-chart wiring uses `global.dnpm.*`: the only values a subchart and a
parent can share, and the same mechanism `flame-hub` uses for its PostgreSQL
coordinates. The parent's `values.yaml` pre-wires the dependency with
tpl-rendered expressions evaluated in the subchart's context, so the operator
sets the hostname once:

```yaml
global:
  dnpm:
    hostname: dnpm.example.org
    tls: true
authup:
  auth:
    existingSecret: '{{ .Values.global.dnpm.auth.secretName }}'
    systemClientEnabled: true
  server:
    publicUrl: '{{ printf "%s://%s/auth/" (ternary "https" "http" .Values.global.dnpm.tls) .Values.global.dnpm.hostname }}'
    ingress:
      hostname: '{{ .Values.global.dnpm.hostname }}'
      path: /auth(/|$)(.*)
      pathType: ImplementationSpecific
```

This requires `authup/helm` >= 0.2.2: 0.2.0 and 0.2.1 shipped a closed
(`additionalProperties: false`) `global` schema node that rejected the extra
`dnpm` key outright, aborting the render on every install, since Authup is
an unconditional dependency and always renders.

Deliberate deviations from compose: the Authup subchart keeps its own default
database (built-in PostgreSQL) rather than compose's MySQL, and its admin
console stays off, because the DNPM portal is the console.

### 3.6 Persistence and the single-replica invariant

`/dnpm_data` holds the node's records, its logs (when file logging is on) and
the HGNC gene set. `backend.persistence.{enabled,size,storageClass,accessModes,existingClaim}`
with `ReadWriteOnce` and 10Gi by default; `Recreate` update strategy so the old
pod releases the volume before the new one binds it. `backend.replicaCount`
exists and defaults to 1, but `validations.yaml` fails on anything above it:
a named failure ("the backend keeps state on a RWO volume") is a better answer
than a scheduling deadlock on the PVC. Scaling the backend is a real project
question (shared storage, or an application-level story), not a chart knob.

### 3.7 Ingress and topology

The compose reverse proxy defines the public contract of a node:

| Path | Target | Rewrite |
|---|---|---|
| `/` | portal:3000 | none |
| `/api/` | backend:9000 | strip `/api` |
| `/auth/` | authup:3000 | strip `/auth` |
| `/api/*/peer2peer` | backend:9000 | strip `/api`, **mTLS required** |

The chart renders **one Ingress per route** rather than the single shared
Ingress `flame-hub` uses. Their shape works: one object, paths
`/core(/|$)(.*)` … `/()(.*)`, a single `rewrite-target: /$2` that is the
identity rewrite for the root path. But it costs them a hardcoded
`{{ .Release.Name }}-authup-server-core` backend reference, because a parent
cannot ask a subchart for its Service name. Per-route objects avoid that
entirely: the Authup route is rendered by the Authup subchart itself (its
ingress values, including `path`, `pathType` and `annotations`, are all
tpl-rendered), and this chart renders only the routes it owns. All of them
share `global.dnpm.hostname`.

Default annotations follow what a token- and upload-heavy stack actually needs,
which is where compose and `flame-hub` agree:

| Annotation | Value | Why |
|---|---|---|
| `nginx.ingress.kubernetes.io/rewrite-target` | `/$2` | the `/api` and `/auth` prefix strip |
| `nginx.ingress.kubernetes.io/proxy-body-size` | `0` | compose sets `client_max_body_size 0`; ETL uploads die on ingress-nginx's 1m default |
| `nginx.ingress.kubernetes.io/proxy-buffer-size` | `16k` (`256k` on `/auth`) | large auth tokens; `flame-hub` learned this the hard way |
| `nginx.ingress.kubernetes.io/proxy-read-timeout` / `-send-timeout` | `300` | long federated queries and uploads |

TLS follows the one hostname too: `backend.ingress.tls` and
`portal.ingress.tls` default to `null`, which resolves to `global.dnpm.tls` in
the shared Ingress renderer, so the boolean that decides the scheme of every
derived URL also decides whether the routes carry a `tls:` block. An explicit
`true`/`false` pins one route (TLS terminated in front of the controller is
the case for `false`). Authup's `server.ingress.tls` is the exception: its
schema types the value strictly as a boolean and its chart never
`tpl`-renders it, so the parent can only pre-wire a literal, and
`validations.yaml` fails the render when this chart's routes serve TLS and
Authup's does not (an `https://.../auth/` URL behind a plaintext route is a
dead login).

Gateway API `HTTPRoute` is supported in parallel and expresses the rewrite
natively (`URLRewrite` / `ReplacePrefixMatch`), so it needs no
controller-specific annotations at all. Match and rewrite are VALUES
(`backend.route.matches` / `.filters`, and the portal's counterparts), not
derivations: the backend's defaults carry a `PathPrefix: /api` match plus a
`ReplacePrefixMatch: /` rewrite, mirroring the Ingress path exactly. That is
load-bearing rather than cosmetic. A rule without `matches` is the Gateway
API's `PathPrefix "/"` catch-all, and a route's hostname is derived from the
public URL's ORIGIN with the path dropped: with an empty match list the
backend and the portal both claim every request on the shared hostname and
the backend never sees the `/api` strip. `validations.yaml` carries
authup/helm's catch-all guard for both routes, for the case where an operator
empties `matches` while the public URL still carries a path.

Single-host with an `/api` prefix is not a style choice: `HATEOAS_HOST` is
`<BASE_URL>/api`, and that URL is what a site registers with the broker and
what its peers call. The chart also allows a distinct hostname per component
for sites that front them separately.

From the one hostname the chart derives everything: `HATEOAS_HOST`,
`NUXT_PUBLIC_API_URL`, `NUXT_PUBLIC_AUTHUP_URL`, the Authup `publicUrl` and the
trusted origins. The portal's own public URL is `global.dnpm.portalPublicUrl`,
and its position under `global` is load-bearing rather than tidy: Authup's
`server.trustedOrigins` are pre-wired here but rendered in the SUBCHART's
context, which sees `global` and nothing else. While that URL lived under
`portal:` a split-hostname install derived `TRUSTED_ORIGINS` from
`global.dnpm.hostname` alone, so the portal's origin was untrusted, the OAuth2
redirect rejected and every login dead - silently, and unrepairable by hand
because Authup re-asserts the `admin-console` client's redirect URI from its
trusted origins on every boot. The pre-wired list therefore has two entries,
the shared hostname's origin and the portal URL's origin, the second falling
back to the first (Authup `uniq`s the list before joining it, so a duplicate
collapses while an empty element would ship a trailing comma as an origin).
`portal.ingress.hostname` disagreeing with that URL's host fails the render:
it is the same dead login in a different spelling. The portal's SSR-side URLs (`NUXT_API_URL`, `NUXT_AUTHUP_URL`)
default to in-cluster Service URLs, keeping server-side traffic off the
ingress. Compose does the same.

**Protecting the unauthenticated sub-APIs.** `/api/*/peer2peer` and
`/api/*/etl` are not behind the login mechanism; the deployment README is
explicit that they MUST be secured by other means. Because the browser needs
`/api` publicly, these sub-paths need their own, more specific routes:

```yaml
backend:
  peer2peer:
    exposure: mtls        # mtls | public
    clientCASecret: ""    # DNPM CA, required for mtls
    hostname: ""          # "" = same host; a separate FQDN is the README's production shape
  etl:
    exposure: mtls        # mtls | basicAuth | public
    clientCASecret: ""
    basicAuthSecret: ""
```

`mtls` renders a dedicated Ingress for the sub-path with ingress-nginx
client-certificate annotations (`auth-tls-secret`, `auth-tls-verify-client: on`),
overridable per controller; `basicAuth` uses `auth-type: basic` + `auth-secret`;
`public` is an explicit, loudly-noted opt-out for sites reached only through
the polling module or Samply Beam. Missing secret for the selected mode is a
render failure. Each guard is a separate Ingress object and therefore inherits
none of the `/api` route's annotations, so the body/buffer sizes and the proxy
timeouts are carried over onto it explicitly (`pick`ed from
`backend.ingress.annotations`, so retuning the main route retunes the guards):
without that, an ETL upload through the guard would fall back to
ingress-nginx's 60s timeout while the same upload on `/api` gets 300s.

**A separate hostname is the production shape for `mtls`, and for a second
reason beyond ordering.** The ordering of the more specific route over `/api`
is controller behavior (ingress-nginx sorts locations longest-first), which
the chart documents and covers in the render matrix. The stronger reason is
scope: with ingress-nginx the `auth-tls-*` annotations are compiled into the
SERVER block of the hostname they appear on, not into the single location, so
a guard on the shared hostname can make the whole host demand a client
certificate (the portal included). The compose deployment works around
exactly this with a server-level `ssl_verify_client optional` plus a
per-location `403`, which an Ingress object cannot express. Confirming the
behavior needs a live controller (open item 4), so the chart does not guess:
it documents the risk in the values comments and the chart README, warns in
`NOTES.txt` whenever `exposure: mtls` runs without a separate hostname, and
uses separate hostnames in its own README example. A cosmetic third effect of
one shared hostname: every guard claims its own `<name>-tls` secret, so a
single hostname can trigger three or four cert-manager orders.

### 3.8 Broker forward proxy

`brokerProxy.enabled` (default true, matching the default `broker` connector)
runs nginx from a chart-rendered config, carrying the three jobs the compose
forward proxy has:

- outbound mTLS to the DNPM broker (`brokerProxy.upstream`, default
  `https://dnpm.medizin.uni-tuebingen.de`) using the client certificate from
  the Secret, verifying the remote against the CA chain;
- the HGNC mirror (`http://<proxy>:9010/hgnc_complete_set.json`), which is why
  `backend.hgnc.genesetUrl` resolves to the proxy when it is enabled and to
  the official HUGO URL otherwise;
- the `/queueserver/` location used by the polling module, with the site's
  virtual queue host (`brokerProxy.queue.host`).

The template keeps upstream's dynamic-resolution `set $upstream ...` form,
because the simpler `proxy_pass` variant makes nginx refuse to start when the
broker is unreachable at boot: an availability trap that is much worse under
a Kubernetes restart loop than under compose. **Every** location uses it,
including `/queueserver/`. That was measured, not assumed: with the literal
`proxy_pass https://<broker>/` this location shipped with, the real image
answers `nginx -t` with `[emerg] host not found in upstream` and exits 1
whenever the broker host does not resolve, and because both server blocks live
in one file it takes the connector path, the HGNC mirror and the polling
intake on :8080 down with it, on exactly the polling sites that need the queue
location. `/queueserver/` is a regex location with a capture rather than a
prefix location, because a variable upstream passes `$request_uri` unchanged
and the prefix strip the literal form's trailing `/` performed has to be
written out. That form comes with an obligation: nginx resolves a variable upstream itself and never falls back to
`/etc/resolv.conf`, so a missing `resolver` directive turns every proxied
request into a 502. `brokerProxy.resolver` therefore defaults to the
in-cluster DNS Service (`kube-dns.kube-system.svc.cluster.local`) rather than
to `""`; `""` stays available for an upstream reached by literal IP.

Not full request-path parity with compose's nginx: the regex capture requires
the literal `/queueserver/` (trailing slash), where the compose prefix
location matched `/queueserver` too and 301-redirected it to the trailing-
slash form first. Here a request to `/queueserver` without the slash misses
the regex, falls through to `location /`, and reaches the broker literally as
`/queueserver` instead of being redirected. Cosmetic, not a regression: the
broker never served the queue at either form of that bare path, so no request
that used to reach the queue stops reaching it.

**Client certificate material is optional, not mandatory.** An earlier
revision hard-failed the render whenever `brokerProxy.enabled` (the default)
and no certificate was configured, on the reasoning that a proxy with no
certificate cannot do the one job it exists for. That made a bare `helm
install` - and the README's own install one-liners - unable to render at all,
which the reference `dnpm-dip/deployment` compose stack does not do: it ships
dummy PEMs under `certs/*.template.pem` precisely so `docker compose up`
always starts, and the broker link simply does not authenticate until real
certificates replace them. The chart now reaches the same outcome without
shipping key material: `dnpm.brokerProxy.tlsConfigured` (`_broker-proxy.tpl`)
is false when nothing is set, and in that state `broker-proxy/configmap.yaml`
omits `proxy_ssl_certificate`/`proxy_ssl_certificate_key`/
`proxy_ssl_trusted_certificate` rather than pointing them at a Secret nothing
mounts, and `proxy_ssl_verify` is left unset (`off`, nginx's default) rather
than `on` with no trust anchor. The proxy starts and forwards requests; the
broker will not authenticate the connection, and it does not verify the
broker's server certificate either - both loud in `NOTES.txt` and the README,
never silent. A **partial** `brokerProxy.tls` (some but not all of
`clientCert`/`clientKey`/`caChain`) is still a render failure
(`dnpm.brokerProxy.renderSecret`): that combination can only be a typo, never
a deliberate "not on the broker yet" choice.

### 3.9 Polling module

`polling.enabled` renders the HttpPollingModule Deployment plus its
`config.properties` (`queue`, `target`, timeouts). Its `target` cannot be the
backend Service directly: the module forwards the queued request path
verbatim, and those paths carry the `/api` prefix that the backend does not
serve: the reason compose points it at the reverse proxy instead of the
backend (commit `05dd705`, "URI-prefix-removal problem"). With the reverse
proxy gone, the chart adds a small **intake** server block to the broker-proxy
nginx that strips `/api` and forwards to the backend Service, and points
`target` there. Ingress is not involved, so polling sites need no public
peer2peer route at all.

### 3.10 HGNC gene set

`backend.hgnc.genesetUrl` maps to `HGNC_GENESET_URL`, defaulting to the broker
proxy when it is enabled, otherwise to the official HUGO URL. The
file-provision path (dropping `hgnc/hgnc_complete_set.json` into the data
volume) works unchanged through the PVC, and the application's packaged
fallback covers a failed fetch. No CronJob: the application already refreshes
on its own schedule, and a chart-owned refresher would be a second, competing
mechanism.

### 3.11 Security posture

`podSecurityContext` / `containerSecurityContext` blocks per workload, with
the hardening these images actually accept: `allowPrivilegeEscalation: false`,
every capability dropped, the `RuntimeDefault` seccomp profile. The broker
proxy is the one exception: it adds `CHOWN`, `SETUID` and `SETGID` back (see
below), because the official nginx image drops root to its own `nginx`
worker user at startup and cannot do that without them.

**`runAsNonRoot` is false, deliberately, on every workload.** All four images
this chart runs are root images, verified by running them rather than by
reading them:

```
docker run --rm --entrypoint id <image>
ghcr.io/dnpm-dip/api-gateway:1.3.2          uid=0(root)
ghcr.io/dnpm-dip/portal:1.35.0              uid=0(root)
ghcr.io/dnpm-dip/http-polling-module:1.2.0  uid=0(root)
nginx:1.31-alpine                           uid=0(root)
```

`runAsNonRoot: true` without a `runAsUser` is not a hardening on such an
image, it is a deployment that never starts: the kubelet rejects the pod with
"container has runAsNonRoot and image will run as root". The chart therefore
emits `runAsUser: 0` / `runAsNonRoot: false`, matching `authup/helm`'s posture
for the same class of image. The nginx forward proxy is not an exception
either, although its image ships an `nginx` user: started as uid 101 with this
chart's own rendered config it exits immediately with
`mkdir() "/var/cache/nginx/client_temp" failed (13: Permission denied)` (also
verified by running it), so pinning 101 would have been the same
never-starts-in-any-scenario bug with a more plausible-looking value. An
operator who wants a non-root deployment supplies an image built for it and
sets both keys. `readOnlyRootFilesystem` stays false pending open item 3.

Running as root is not enough on its own: with `capabilities.drop: ["ALL"]`
(the default for every workload) the nginx master can still not hand its
workers off to the `nginx` user, because that hand-off is itself a privileged
operation gated by capabilities, independent of uid 0. Verified by running
`nginx:1.31-alpine` under the chart's exact rendered config and security
context:

```
runAsUser: 0, drop: ["ALL"]              chown("/var/cache/nginx/client_temp", 101)
                                          failed (1: Operation not permitted), exit 1
runAsUser: 0, drop: ["ALL"], add: ["CHOWN"]
                                          master starts, every worker "exited with
                                          fatal code 2 and cannot be respawned"
runAsUser: 0, drop: ["ALL"], add: ["CHOWN", "SETUID", "SETGID"]
                                          master and all workers start and stay up
```

The broker proxy's `containerSecurityContext.capabilities` is therefore the
one workload that adds `CHOWN`, `SETUID` and `SETGID` back on top of
`drop: ["ALL"]`.

NetworkPolicies per component, opt-in:
portal → backend + Authup, backend → database/Authup/broker proxy, ingress →
portal/backend. ServiceAccount shared by the workloads, token automount off by
default.

### 3.12 Standard chrome

Per workload: `image` (registry/repository/tag/digest/pullPolicy),
`resources`, `nodeSelector`, `tolerations`, `affinity` (+ `podAffinityPreset`
helpers), `topologySpreadConstraints`, `priorityClassName`, `podLabels`,
`podAnnotations`, `extraEnvVars`/`extraEnvVarsCM`/`extraEnvVarsSecret`,
`extraVolumes`/`extraVolumeMounts`, `initContainers`, `sidecars`,
`lifecycleHooks`, `command`/`args`, `terminationGracePeriodSeconds`, `pdb`,
`hpa` (portal only), `diagnosticMode`. Repo-wide: `global`, `nameOverride`,
`fullnameOverride`, `namespaceOverride`, `commonLabels`, `commonAnnotations`,
`extraDeploy`. No `useHelmHooks`: `authup/helm` needs it to govern its
pre-upgrade migration Job, and this chart renders no hook of any kind (the
api-gateway migrates its own data on boot), so the value would be a knob over
nothing.

Checksum annotations roll the pods when their env, config files or referenced
Secrets change, each guarded by the condition its source renders under;
`disableRestartOnChanges` opts out.

### 3.13 Fail-fast validations (`validations.yaml`)

Cross-field rules the JSON schema cannot express, each rendering nothing and
failing loudly:

- `site.id` / `site.name` missing, or a combined value not matching `ID:Name`
  (the broker rejects malformed site identifiers).
- No hostname while any ingress or route is enabled; any URL value without a
  scheme (asserted again after `tpl` rendering, as in `authup/helm`).
- `authup.auth.systemClientEnabled` not true (the backend cannot
  authenticate); the shared auth Secret name/key diverging between
  `global.dnpm.auth.secretName` and `authup.auth.existingSecret` (or the two
  charts' `secretKeys`).
- `connector.type: peer2peer` with an empty peer list; `connector.type: broker`
  with neither the broker proxy enabled nor an explicit broker base URL.
- `peer2peer.exposure: mtls` (or `etl.exposure: mtls`/`basicAuth`) without its
  secret.
- `polling.enabled` without a queue upstream, or with `brokerProxy.enabled: false`.
- Backend replica count > 1, and persistence disabled without an explicit
  `backend.persistence.acknowledgeEphemeral` opt-in (data loss on restart).

### 3.14 NOTES.txt

Prints the computed URLs (portal, API, Authup), how to retrieve the generated
admin password and system-client secret, which endpoints are publicly
reachable and under what protection, the GitOps caveat for generated secrets,
and the site identifier as the broker will see it.

## 4. Repo infrastructure

### 4.1 Versioning and release

release-please (`release-type: helm`, component `dnpm-dip`,
`skip-github-release`) owns `Chart.yaml`'s `version`, `CHANGELOG.md` and the
manifest. `appVersion` tracks the api-gateway release the chart is validated
against, not the deployment repo's version and not the chart version.
Conventional Commits with the chart name as scope (`feat(dnpm-dip): ...`).

A `skip-github-release` chart package with no other package starves
release-please of a real release: `releases_created` never fires, so a
publish step cannot honestly gate on it, and worse, the label bookkeeping
deadlocks. release-please marks its release PR `autorelease: pending` and only
clears that label in the release step it is told to skip; after the first
merged release PR every later run then aborts PR creation with "There are
untagged, merged release PRs outstanding" while still exiting 0, so releases
silently stop. `PrivateAIM/helm` hit this and fixed it with a root package
(`"."`, `component: root`, `release-type: simple`) that owns a real GitHub
release, joined to the chart package by the `linked-versions` plugin
(`groupName: global`, components `root` and `dnpm-dip`) so both carry one
version and one manifest/version-file update lands in the same release PR.
This chart adopts the same mechanism: `version.txt` is the root package's
version file, `.release-please-manifest.json` tracks both `.` and
`charts/dnpm-dip`, and the chart package keeps `skip-github-release` (chart-
releaser, not release-please, still owns the chart's tag and release).

Publishing is `tada5hi/hevi@v2` on every master push, gated on
`releases_created` from the root package's real release (idempotent through
`--skip-existing` and `push-skip-existing` on top of that), plus a retained
`workflow_dispatch` recovery path for a publish that failed on its own after
a version bump already merged. Artifacts: GitHub release `dnpm-dip-<version>`,
`index.yaml` on `gh-pages`, and `oci://ghcr.io/dnpm-dip/helm`.

### 4.2 CI

`lint-test.yaml`: `ct lint`, helm-docs and values.schema.json drift gates
(`git status --porcelain`, so untracked output counts), the values-coverage
audit, `ah lint` for the Artifact Hub annotations, and a `ct install` on kind
gated on `ct list-changed`. The install timeout is generous: JVM boot plus
catalog loading plus a first HGNC fetch.

Scenario matrix (`ci/*-values.yaml`): default (Authup subchart, built-in
postgres), broker proxy + polling, peer2peer connector, a headless
(portal-less) node, and two ingress scenarios (one shared hostname over TLS
with both sub-API guards on their own FQDNs, and the portal on a hostname of
its own). The ingress files exist because `make template` renders ONLY
`ci/*-values.yaml`: while none of them enabled an Ingress, the chart's
headline feature - URL derivation - was exercised by nothing at all, in
neither the render matrix nor kind, and three of the findings that hid behind
that gap were URL/ingress bugs. kind still has no ingress controller, so the
install proves the objects render and apply, not that a controller honors
them; the routing semantics stay a documented open item (item 4).

### 4.3 Dependency automation

renovate with the `helm-values`, `helmv3` and `github-actions`
managers: image tags in `values.yaml`, the Authup subchart version in
`Chart.yaml`, and workflow actions, all as Conventional Commits. Because the
dependency is a *published* chart, this is the whole story:
`PrivateAIM/helm`'s release-please `extra-files` jsonpath trick (bumping a
dependency pin inside a consumer's `Chart.yaml` in the same release PR) exists
for `file://` dependencies inside one repo and is not needed here.

## 5. Deliberate non-goals (with receipts)

| Not doing | Because |
|---|---|
| An in-cluster nginx reverse proxy | Ingress controllers already do TLS, routing and client-cert verification; an extra hop plus a mirrored `nginx.conf` is the config treadmill this repo family avoids |
| Vendoring Authup templates | `authup/helm` exists, is maintained by the same author, and already solves secrets/DB/migrations |
| A role-loop over backend/portal deployments | authentik built the DRY loop and reverted it (PR #163) |
| A `central-data-node` chart in this pass | separate deployment repo, separate lifecycle; the layout leaves room for it |
| Mirroring the application's config schema in templates | only the connector block is operator-facing; the rest is raw-with-defaults |
| A CronJob refreshing the HGNC gene set | the application already fetches and falls back on its own |
| Backend HPA / multi-replica | filesystem state on a RWO volume; a replica count would be a data-loss knob |
| A "no database" or sqlite mode | Authup requires a database; the DIP backend requires its volume |
| helm-unittest, chart signing, policy gates on day one | none of the cohort ships them; the render matrix plus kind install is the safety net |
| Chart version == appVersion | strands chart fixes between application releases |
| A `Chart.yaml` `icon:` | `helm lint` reports the omission at `[INFO]` level and does not fail on it. DNPM:DIP publishes no logo asset with a stated license, and inventing branding for someone else's project, or vendoring an unlicensed favicon out of the portal image, is worse than an artifacthub default icon. Add the line the day upstream ships a licensed asset |

## 6. Open items

Items 1 and 2 were carried into implementation and are now CLOSED, verified
against the pinned Authup version and the running images rather than assumed.
Items 3, 4 and 5 remain genuinely open.

1. ~~**`ADDITIONAL_DOMAINS` and `AUTHORIZE_REDIRECT_URL`.**~~ RESOLVED: they
   do not exist in the env surface of the Authup release this chart pins
   (beta.62). Authup's model is `PUBLIC_URL` + `TRUSTED_ORIGINS`, both wired
   by this chart and verified in a render: `authup.server.publicUrl` and
   `authup.server.trustedOrigins` are pre-wired from `global.dnpm.*` in
   `values.yaml`. Nothing needs routing through `server.config`.
2. ~~**The portal's OAuth2 client.**~~ RESOLVED: `admin-console` is a built-in
   per-realm client in Authup, seeded with the realm itself and independent of
   whether the admin-console UI is deployed. `adminConsole.enabled=false`
   (this chart's default, since the DNPM portal is the console) does not
   remove it, so `portal.authupClientId: admin-console` in realm `master`
   works as compose relies on it. The `FileProvisioningSource` fallback
   (`authup.server.provisioning.existingConfigMap`, as `flame-hub` uses it)
   stays available for a site that wants its own client instead.
3. **Read-only root filesystem** per image, to be settled in the kind matrix
   rather than claimed here. Partly answered already: all four images run as
   root (`docker run --rm --entrypoint id <image>`, see §3.11), which is why
   `runAsNonRoot` is false everywhere; what remains open is whether each image
   tolerates `readOnlyRootFilesystem: true` given a writable `/dnpm_data`, a
   tmp dir, and (for nginx) a writable `/var/cache/nginx` and `/var/run`,
   which are exactly the paths that made uid 101 fail.
4. **ingress-nginx route ordering** for the peer2peer/ETL sub-path guards, to
   be confirmed on a real controller; the separate-hostname shape is the
   structural fallback if ordering proves unreliable. The same live-controller
   check settles the second, sharper question §3.7 raises: whether an
   `auth-tls-verify-client: on` guard on a shared hostname makes the entire
   server block demand a client certificate. Until it is answered on a real
   cluster, the chart documents and warns rather than guessing.

5. **The backend's Authup permission/role model is established once, at boot,
   and the pod stays Ready when it fails.** Measured against
   `ghcr.io/dnpm-dip/api-gateway:1.3.2` with Authup unreachable at boot and
   then reachable again:

   ```
   Listening for HTTP on :9000          <- Ready here
   StandaloneAuthupClient - Setting up permission/role model
   ERROR  Error(s) occurred setting up permission/role model
   [Authup up and serving for the next 8 minutes]
   grep -c "permission/role model" = 2   (one INFO + one ERROR: ONE attempt, no retry)
   docker state: running, health=healthy, restarts=0
   ```

   Peer discovery and the HGNC fetch both log `retrying in 15 s`; this call
   does not, and it does not fail the process either. The node then serves
   forever with no permission/role model while `/peer2peer/status` returns
   200, and every login is authorization-broken.

   **No readiness signal exists to reflect it.** Checked, not assumed: the
   only endpoints the compiled routers expose are `/peer2peer/status`,
   `/peer2peer/meta-info`, `/admin/connection-report` and the per-usecase
   paths; with Authup reachable and unreachable the first two and `/` return
   identical 200 responses, and `/admin/connection-report` answers 401 in
   both states (it needs a bearer token, so no kubelet probe can use it).
   `StandaloneAuthupClient`'s own `setupResult` future is a private field that
   no other class in the image references. So readiness cannot be made to
   express this, and the chart does not pretend otherwise.

   What the chart does instead: `backend.waitForAuthup` polls a
   DATABASE-BACKED Authup endpoint (`/realms`) rather than its liveness `/`,
   requires several consecutive successes, and bounds each attempt. The
   difference is measured too: with Authup's PostgreSQL stopped, `GET /`
   answers `200` (which is what Authup's own chart probes, and therefore what
   its Service readiness means) while `GET /realms` answers `500`. This
   narrows the race but cannot close it: init containers do not re-run when
   the backend container restarts, and there is an unguarded ~17s JVM boot
   window after the init container passes. `NOTES.txt` and the chart README
   name the log lines to grep for and the
   `kubectl rollout restart deployment/<release>-dnpm-dip-backend` that
   repairs it. Closing this properly needs an upstream change: a retry around
   the setup call, or an endpoint that reports its result.
