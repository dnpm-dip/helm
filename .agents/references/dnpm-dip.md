# dnpm-dip (the application)

Local checkouts: `/opt/projects/dnpm/backend-core` (the api-gateway's Scala
source, sbt project - no Dockerfile/entrypoint checked out at this path, so
the actual image build lives in a repo not present locally; treat entrypoint
facts below as sourced from `dnpm-dip/deployment`'s compose file and
`DESIGN.md`, not from a verified `entrypoint.sh`), `/opt/projects/dnpm/portal`
(Nuxt SSR portal), `/opt/projects/dnpm/deployment` (the reference
docker-compose stack - the spec this chart translates), and
`/opt/projects/dnpm/central-data-node` (a separate JVM workload, out of scope
for this chart today, see `DESIGN.md` §2's note about a future
`charts/central-data-node`). Chart `appVersion` `1.3.2`.

The chart is not a re-imagination of `docker-compose.yml`: every deviation
from it is recorded in `DESIGN.md` with a reason. When compose changes (a new
env var, a new service, a different default), re-diff
`/opt/projects/dnpm/deployment/docker-compose.yml` against this table.

## Backend (api-gateway) - compose service `backend`

Verified directly against `docker-compose.yml`'s `backend:` service block:

| compose env | Chart counterpart |
|---|---|
| `LOCAL_SITE=${BACKEND_LOCAL_SITE}` (format `{Site-ID}:{Site-name}`, e.g. `UKT:Tübingen`) | `site.id` + `site.name`, composed in `dnpm.backend.configEnv` |
| `RD_RANDOM_DATA` / `MTB_RANDOM_DATA` (default `-1`) | `backend.randomData.rd` / `.mtb` |
| `HATEOAS_HOST=${BASE_URL}/api` | `dnpm.apiUrl` (`_urls.tpl`) |
| `CONNECTOR_TYPE` (default `broker`) | `backend.connector.type` |
| `AUTHUP_URL=client://system:${AUTHUP_SECRET}@http://authup:3000` (one env, credential inline) | `dnpm.backend.secretEnv`'s `$(DNPM_AUTHUP_CLIENT_SECRET)` composition - see `architecture.md` rule 6 |
| `HGNC_GENESET_URL` (default the official HUGO URL) | `backend.hgnc.genesetUrl`, falling back to the in-chart broker proxy or the same HUGO URL |
| `TZ` (default `Europe/Berlin`) | `backend.timezone` |
| `ACTIVE_FEDERATED_QUERY_USE_CASES` (empty by default) | `backend.federatedQueryUseCases` (list, joined with `,`) |
| Volumes: `./backend-config:/dnpm_config` (bind mount), `backend-data:/dnpm_data` (named volume) | `backend/configmap-config.yaml` mounted at `/dnpm_config`; `backend.persistence` PVC (or emptyDir) mounted at `/dnpm_data`, both via `dnpm.backend.volumes` in `_backend-env.tpl` |
| `depends_on: authup: condition: service_healthy` | no chart equivalent (Kubernetes has no compose-style startup ordering); the backend's own startup probe budget assumes Authup may not be ready instantly, since nothing blocks the backend pod from starting first |

No `HTTP_PORT` env is set in compose (the image's own default, `9000`, is
used as-is) and no `command:`/entrypoint override is set either - this
matches `deployment.yaml`'s decision not to provide a default `args:`
fallback for the backend container (see `architecture.md` rule 1 / the
Task 8 report under `.superpowers/`).

### `/dnpm_config`'s three files

`/opt/projects/dnpm/deployment/backend-config/` holds the real fixture files
the chart's `backend/configmap-config.yaml` generates equivalents of:
`config.xml`, `production.conf`, `logback.xml` (plus `*.template.*`
variants). `config.xml`'s real shape (verified by reading the checked-out
file):

```xml
<Config>
  <Connector>
    <Broker baseURL="http://nginx:9010"/>          <!-- CASE 1: broker -->
    <UpdatePeriod minutes="30"/>                     <!-- optional -->
    <!-- CASE 2: peer2peer -->
    <!-- <Peer id="UKBsp" name="Beispielhausen" baseUrl="..."/> -->
    <!-- <Timeout seconds="30"/> -->                  <!-- optional, either case -->
  </Connector>
</Config>
```

This is exactly what `dnpm.backend.brokerBaseUrl` +
`backend/configmap-config.yaml`'s generated `config.xml` reproduce (chart's
forward proxy Service in place of compose's `nginx:9010`).

## Portal - compose service `portal`

`entrypoint.sh` (verified, `/opt/projects/dnpm/portal/entrypoint.sh`):
force-exports `HOST=0.0.0.0` and `PORT=3000` before `exec npm run "$1"
--workspace=packages/portal` - confirms `DESIGN.md` §3.1's "container ports
are fixed, not values" claim for the portal (not yet built in this chart;
when it is, `containerPort` must be a template literal `3000`, mirroring the
backend's `9000`).

compose env (`portal:` service block): `NUXT_API_URL` /
`NUXT_AUTHUP_URL` (in-cluster, server-side SSR calls - no ingress hop) vs.
`NUXT_PUBLIC_API_URL` / `NUXT_PUBLIC_AUTHUP_URL` (browser-facing, via
`BASE_URL`). This public/private URL pair split is the pattern
`dnpm.apiUrl` / `dnpm.authup.internalUrl` vs. `dnpm.authup.publicUrl`
already establishes in `_urls.tpl` / `_authup.tpl` - the portal's own
`portal/configmap-env.yaml` (not built yet) should reuse those same helpers
rather than re-deriving the URLs.

## Authup - compose service `authup`

compose seeds `ADDITIONAL_DOMAINS=${BASE_URL}` and
`AUTHORIZE_REDIRECT_URL=${BASE_URL}` in addition to `PUBLIC_URL` - these are
`DESIGN.md`'s open item #1 (neither is a first-class value in `authup/helm`
as of the pinned 0.2.2; verify whether the pinned Authup version still reads
them before assuming they're dead). compose also runs Authup against MySQL
(`DB_TYPE=mysql`) with `CLIENT_SYSTEM_SECRET_RESET=true`; the chart
deliberately diverges (Authup's own built-in PostgreSQL, no forced secret
reset) per `DESIGN.md` §3.5's "deliberate deviations from compose" note.

## Reverse proxy - compose service `nginx`

`nginxproxy/nginx-proxy`, driven by container labels (not visible from the
compose file alone - the per-service `VIRTUAL_HOST`/`VIRTUAL_PORT`-style
labels live in an env file this checkout doesn't include). The routing table
`DESIGN.md` §3.7 documents (`/`, `/api/`, `/auth/`, `/api/*/peer2peer`) is
the authoritative source for what this chart's Ingress/HTTPRoute templates
(not built yet) must reproduce; re-derive from the real nginx config under
`/opt/projects/dnpm/deployment/nginx/` if the routing table ever needs
re-verification.

## Polling module - compose service `polling_module` (profile `polling`)

Mounts `./polling-config/config.properties:/opt/config.properties`; not
started by default (compose `profiles: [polling]`). See `DESIGN.md` §3.9 for
why its `target` must point at the broker-proxy's intake block rather than
the backend Service directly.
