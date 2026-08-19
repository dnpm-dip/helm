# dnpm-dip (the application)

Local checkouts: `/opt/projects/dnpm/backend-core` (the api-gateway's Scala
source, sbt project - no Dockerfile/entrypoint checked out at this path, so
the image's actual entrypoint script is NOT verifiable from this checkout;
entrypoint facts below are sourced from `DESIGN.md` and from what compose
and the deployment README document about the image's behavior, not from a
read `entrypoint.sh`), `/opt/projects/dnpm/portal` (Nuxt SSR portal, has a
checked-out `Dockerfile` + `entrypoint.sh`, both read and verified below),
`/opt/projects/dnpm/deployment` (the reference docker-compose stack - the
spec this chart translates, READ-ONLY), and `/opt/projects/dnpm/central-data-node`
(a separate JVM workload with its own `Dockerfile`, out of scope for this
chart today, see `DESIGN.md` §2's note about a future `charts/central-data-node`).
No `http-polling-module` checkout exists locally; its contract is known only
through compose's `polling_module` service and `polling-config/config.properties`.
Chart `appVersion` `1.3.2`.

The chart is not a re-imagination of `docker-compose.yml`: every deviation
from it is recorded in `DESIGN.md` with a reason. When compose changes (a new
env var, a new service, a different default), re-diff
`/opt/projects/dnpm/deployment/docker-compose.yml` against this table.

## Backend (api-gateway) - compose service `backend`

Verified directly against `docker-compose.yml`'s `backend:` service block
and `/opt/projects/dnpm/deployment/README.md`:

| compose env | Chart counterpart |
|---|---|
| `LOCAL_SITE=${BACKEND_LOCAL_SITE}` (format `{Site-ID}:{Site-name}`, e.g. `UKT:Tübingen`) | `site.id` + `site.name`, composed in `dnpm.backend.configEnv` (`_backend-env.tpl`) |
| `RD_RANDOM_DATA` / `MTB_RANDOM_DATA` (default `-1`) | `backend.randomData.rd` / `.mtb` |
| `HATEOAS_HOST=${BASE_URL}/api` | `dnpm.apiUrl` (`_urls.tpl`) |
| `CONNECTOR_TYPE` (default `broker`) | `backend.connector.type` |
| `AUTHUP_URL=client://system:${AUTHUP_SECRET:-start123}@http://authup:3000` (one env, credential inline) | `dnpm.backend.secretEnv`'s `$(DNPM_AUTHUP_CLIENT_SECRET)` composition - see `architecture.md` rule 6 |
| `HGNC_GENESET_URL` (default the official HUGO URL) | `backend.hgnc.genesetUrl`, falling back to the in-chart broker proxy when enabled, else the same HUGO URL |
| `TZ` (default `Europe/Berlin`) | `backend.timezone` |
| `ACTIVE_FEDERATED_QUERY_USE_CASES` (empty by default) | `backend.federatedQueryUseCases` (list, joined with `,`) |
| Volumes: `./backend-config:/dnpm_config` (bind mount), `backend-data:/dnpm_data` (named volume) | `backend/configmap-config.yaml` mounted at `/dnpm_config`; `backend.persistence` PVC (or emptyDir) mounted at `/dnpm_data`, both via `dnpm.backend.volumes`/`volumeMounts` in `_backend-env.tpl` |
| No `HTTP_PORT` set (image default `9000` used as-is) | Fixed template literal `9000`; never a value (see `architecture.md` rule 1) |
| `depends_on: authup: condition: service_healthy` | No chart equivalent (Kubernetes has no compose-style startup ordering); the backend's own startup probe budget (60 x 5s) assumes Authup may not be ready instantly, since nothing blocks the backend pod from starting first |

The `GET /peer2peer/status` healthcheck on port 9000 and the JVM's three
mandatory `-Dconfig.file`/`-Dlogger.file`/`-Ddnpm.dip.config.file` properties
are asserted in `DESIGN.md` §3.1/§3.3, not independently visible in this
checkout (no api-gateway Dockerfile is present locally) - treat them as
carrying `DESIGN.md`'s authority, and re-verify against a real image if that
authority is ever in doubt.

### `/dnpm_config`'s three files

`/opt/projects/dnpm/deployment/backend-config/` holds the real fixture files
the chart's `backend/configmap-config.yaml` generates equivalents of:
`config.xml`, `production.conf`, `logback.xml` (plus `*.template.*` variants
with the `${VAR}` placeholders substituted by `init.sh`). `config.template.xml`'s
real shape (verified by reading the checked-out file):

```xml
<Config>
  <Connector>
    <Broker baseURL="http://nginx:9010"/>            <!-- CASE 1: broker -->
    <UpdatePeriod minutes="30"/>                       <!-- optional -->
    <!-- CASE 2: peer2peer -->
    <!-- <Peer id="UKBsp" name="Beispielhausen" baseUrl="..."/> -->
    <!-- <Timeout seconds="30"/> -->                    <!-- optional, either case -->
  </Connector>
</Config>
```

This is exactly what `dnpm.backend.brokerBaseUrl` + `backend/configmap-config.yaml`'s
generated `config.xml` reproduce (the chart's forward-proxy Service in place
of compose's `nginx:9010`). `production.template.conf` (also read) confirms
the chart's `backend.play.maxMemoryBuffer` (`http.parser.maxMemoryBuffer`)
and `backend.play.allowedHosts` (toggling the `AllowedHostsFilter` disable
line) map onto real upstream keys; the CORS block is otherwise reproduced
verbatim, unconfigurable, matching `DESIGN.md`'s "CORS stays as upstream
ships it" note. Every value the chart interpolates into the generated
`config.xml`/`logback.xml` goes through `dnpm.xmlEscape` (defined in
`configmap-config.yaml`) since Sprig has no XML escaper and operator-supplied
strings (site names, peer names, log levels) could otherwise break the XML.

## Portal - compose service `portal`

`entrypoint.sh` (verified, `/opt/projects/dnpm/portal/entrypoint.sh`):

```sh
export HOST=0.0.0.0
export PORT=3000
exec npm run "$1" --workspace=packages/portal
```

Force-exports `HOST`/`PORT` before `npm run`, confirming `DESIGN.md` §3.1's
"container ports are fixed, not values" claim for the portal too:
`templates/portal/deployment.yaml`'s `containerPort` is a template literal
`3000`, mirroring the backend's `9000` - no chart-set `PORT` env would have
any effect.

compose env (`portal:` service block, verified):

| compose env | Purpose | Chart counterpart |
|---|---|---|
| `NUXT_API_URL=http://backend:9000/` | in-cluster, server-side SSR calls to the backend (no ingress hop) | in-cluster backend Service URL (`dnpm.portal.internalApiUrl`) |
| `NUXT_PUBLIC_API_URL=${BASE_URL}/api/` | browser-facing API URL | `dnpm.apiUrl` (via `dnpm.portal.apiUrl`) |
| `NUXT_AUTHUP_URL=http://authup:3000/` | in-cluster, server-side SSR calls to Authup | `dnpm.authup.internalUrl` (`_authup.tpl`) |
| `NUXT_PUBLIC_AUTHUP_URL=${BASE_URL}/auth/` | browser-facing Authup URL | `dnpm.authup.publicUrl` (`_urls.tpl`) |

This public/private URL pair split is the pattern `dnpm.apiUrl` /
`dnpm.authup.internalUrl` vs. `dnpm.authup.publicUrl` already establishes;
`templates/portal/configmap-env.yaml` (via `dnpm.portal.configEnv` in
`_portal-env.tpl`) reuses those same helpers rather than re-deriving the
URLs.

## Authup - compose service `authup`

compose env (verified): `ADDITIONAL_DOMAINS=${BASE_URL}`,
`PUBLIC_URL=${BASE_URL}/auth/`, `AUTHORIZE_REDIRECT_URL=${BASE_URL}`,
`CLIENT_SYSTEM_ENABLED=true`, `CLIENT_SYSTEM_SECRET=${AUTHUP_SECRET:-start123}`,
`CLIENT_SYSTEM_SECRET_RESET=true`, `DB_TYPE=mysql` (+ `DB_HOST`/`DB_USERNAME`/
`DB_PASSWORD`/`DB_DATABASE`). `ADDITIONAL_DOMAINS` and `AUTHORIZE_REDIRECT_URL`
are `DESIGN.md`'s open item #1: neither is a first-class value in `authup/helm`
0.2.2 (whose model is `PUBLIC_URL` + `TRUSTED_ORIGINS`, both already wired
through `authup.server.publicUrl`/`trustedOrigins`) - unresolved whether the
pinned Authup image version still reads either env, or whether they were
superseded by the `TRUSTED_ORIGINS` model. `CLIENT_SYSTEM_SECRET_RESET=true`
is compose-only behavior this chart deliberately does not reproduce (a
reset-on-every-boot secret is incompatible with the chart's lookup-reuse-generate
Secret). compose runs Authup against MySQL; the chart deliberately diverges
to Authup's own built-in PostgreSQL default per `DESIGN.md` §3.5's "deliberate
deviations from compose" note.

## Reverse proxy - compose service `nginx` (reverse-proxy half)

Contrary to what an earlier draft of this file assumed, the routing table
IS checked into this repo and was read directly:
`/opt/projects/dnpm/deployment/nginx/sites-available/reverse-proxy.template.conf`
(one `server { listen 80; ... }` block, mutual TLS optional at the server
level via `ssl_verify_client optional`):

```nginx
location ~ /api(/.*)?/peer2peer {
  if ($ssl_client_verify != "SUCCESS") { return 403; }
  rewrite ^/api(.*)$ $1 break;          # strips /api before proxying
  proxy_pass http://backend:9000;
}
location /api/ {
    proxy_pass http://backend:9000/;    # trailing slash on both sides strips /api
}
location /auth/ {
    proxy_pass http://authup:3000/;
}
location / {
    proxy_pass http://portal:3000;
}
```

This is the authoritative source `DESIGN.md` §3.7's routing table (`/`,
`/api/`, `/auth/`, `/api/*/peer2peer`) transcribes; it is what this chart's
per-route Ingress/HTTPRoute templates (`templates/backend/{ingress,
ingress-peer2peer,ingress-etl,httproute}.yaml`, `templates/portal/{ingress,
httproute}.yaml`) reproduce. The
`/peer2peer` location's `if ($ssl_client_verify != "SUCCESS") { return 403 }`
plus the `rewrite ... break` (rather than relying on trailing-slash
`proxy_pass` stripping alone) is why the chart's own peer2peer mTLS route
needs its own dedicated Ingress object, not a location-style rule layered
onto the shared `/api` route (ingress-nginx has no per-path mTLS override,
only per-Ingress annotations).

The `README.md`'s "Securing Backend APIs" section (read) confirms the ETL
API (`/api/{usecase}/etl/...`) is the second unauthenticated sub-API
alongside peer2peer, and documents the exact same three securing options
`DESIGN.md` §3.7 models as `backend.etl.exposure`: mutual TLS (against
either the DNPM CA or a whitelisted client cert), HTTP Basic Auth, or an
explicit public opt-out.

## Forward proxy - compose service `nginx` (forward-proxy half, same container)

One `nginxproxy/nginx-proxy` container serves BOTH the reverse-proxy config
above and the forward-proxy config below via `sites-enabled/`; the chart
splits these into a shared-nothing Ingress (reverse half) and a separate
`broker-proxy/` Deployment (forward half) because outbound mTLS has no
Kubernetes-native equivalent (`DESIGN.md` goal #1).
`/opt/projects/dnpm/deployment/nginx/sites-available/forward-proxy.template.conf`
(read): `server { listen 9010; ... }`, presents the client certificate
(`dnpm-client-cert.pem`/`dnpm-client-key.pem`) for outbound mTLS and verifies
the remote broker against `ca-chain.pem`. Its active `location /` block
deliberately uses dynamic upstream resolution:

```nginx
location / {
  proxy_set_header Host $host;
  set $upstream https://dnpm.medizin.uni-tuebingen.de$request_uri;
  proxy_pass $upstream;
}
```

with a commented-out simpler `proxy_pass https://dnpm.medizin.uni-tuebingen.de;`
alternative right below it, whose own comment explains why it is NOT the
active form: a plain `proxy_pass` to a fixed host makes nginx refuse to
start if the broker is unreachable at container boot. This is exactly the
"availability trap... much worse under a Kubernetes restart loop" `DESIGN.md`
§3.8 cites, and confirms the chart's `broker-proxy` template must keep the
`set $upstream ...` form, never simplify it to `proxy_pass` even though the
latter is what nginx idiom would normally prefer.

A commented-out `location /queueserver/` block in the same file (also read)
is the polling module's queue proxy, disabled by default in this fixture:

```nginx
# location /queueserver/ {
#   proxy_set_header Host "ukx.queue.dnpm.de";   # TODO: site's virtual queue host
#   proxy_pass https://dnpm.medizin.uni-tuebingen.de/;
# }
```

`brokerProxy.queue.host` is this chart's equivalent of the `TODO` virtual
host substitution.

## Polling module - compose service `polling_module` (profile `polling`)

Mounts `./polling-config/config.properties:/opt/config.properties`; not
started by default (compose `profiles: [polling]`). Its real content (read,
`/opt/projects/dnpm/deployment/polling-config/config.properties`):

```properties
queue=http://nginx:9010/queueserver
target=http://nginx:80
timeoutOnFail=20
queueWaitingTime=30
connectionTimeout=120
```

`target` points at the REVERSE proxy's port 80 root, not the backend Service
directly (`http://nginx:80`, which the reverse-proxy config above then
forwards through `/api/` with its prefix strip) - confirming `DESIGN.md`
§3.9's claim that the module forwards queued request paths verbatim and
those paths carry the `/api` prefix the backend does not itself serve. With
the reverse proxy dissolved into Ingress in this chart, `DESIGN.md`'s
"intake" server block (a small `/api`-stripping listener added to the
broker-proxy nginx) is the structural replacement for pointing `target` at
`nginx:80` - the polling module's `target` becomes the broker-proxy's intake
port instead. `queue` maps onto `brokerProxy.queue.host` reaching the same
`:9010/queueserver` location documented above.
