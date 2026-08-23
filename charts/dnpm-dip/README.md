# dnpm-dip

![Version](https://img.shields.io/badge/Version-0.2.0?style=flat-square&color=informational) <!-- x-release-please-version -->
![Type: application](https://img.shields.io/badge/Type-application-informational?style=flat-square) ![AppVersion: 1.3.2](https://img.shields.io/badge/AppVersion-1.3.2-informational?style=flat-square)

DNPM:DIP node - API gateway, portal and the plumbing that connects a site to the DNPM broker It deploys:

- **backend** (api-gateway) - the site's OAuth2-protected REST/HATEOAS API,
  its broker/peer2peer connector, and the unauthenticated `/api/*/peer2peer`
  and `/api/*/etl` sub-APIs (see "Protecting the sub-APIs" below).
- **portal** (optional) - the clinician-facing UI; disable with
  `portal.enabled=false` for a headless, API-only node.
- **broker forward proxy** (optional, `brokerProxy.enabled`) - terminates
  outbound client-certificate mTLS to the DNPM broker on the node's behalf.
  With no certificate configured (`brokerProxy.tls.*`), the proxy still
  deploys and starts, but the broker link will not authenticate until real
  certificates are supplied (the chart's equivalent of the reference
  docker-compose deployment's dummy certificates: the node runs, the
  federation does not).
- **HttpPollingModule** (optional, `polling.enabled`) - polls the broker
  proxy's queue for sites that cannot receive inbound federated-query
  callbacks directly.
- [**Authup**](https://authup.org) as a required subchart dependency for the
  IdP the backend and the portal both authenticate against. The portal
  cannot function without it, and there is no external-IdP alternative.

> This chart is pre-1.0: breaking changes land on the middle version digit and
> are documented in [BREAKING.md](./BREAKING.md). Pin your chart version.

## Installing

```bash
helm install my-node oci://ghcr.io/dnpm-dip/helm/dnpm-dip \
  --set site.id=UKT --set site.name=Tuebingen
# or
helm repo add dnpm-dip https://dnpm-dip.github.io/helm
helm install my-node dnpm-dip/dnpm-dip \
  --set site.id=UKT --set site.name=Tuebingen
```

Both commands install the latest published chart version. This chart is
pre-1.0 (see the note above): pin an explicit `--version` in production
rather than tracking latest.

`site.id` and `site.name` are required on every install: together they
compose `LOCAL_SITE`, the identifier the DNPM broker uses for this node.
Neither may contain a colon. No other value is required: the broker forward
proxy deploys and starts without a certificate too, though the broker link
will not authenticate until you set `brokerProxy.tls.*` (see "Typical
production values" below).

## Typical production values

```yaml
site:
  id: UKT
  name: Tuebingen

global:
  dnpm:
    hostname: dnpm.example.org
    tls: true

backend:
  connector:
    type: broker
    broker:
      baseUrl: https://broker.dnpm.example.org
  ingress:
    enabled: true
    # tls is unset above: it follows global.dnpm.tls, like every derived URL
  # a dedicated FQDN per mTLS guard, so a client-certificate requirement can
  # never spill onto the portal's hostname (see "Protecting the sub-APIs")
  peer2peer:
    exposure: mtls
    clientCASecret: dnpm-ca
    hostname: peer2peer.dnpm.example.org
  etl:
    exposure: mtls
    clientCASecret: dnpm-ca
    hostname: etl.dnpm.example.org

# an explicit broker.baseUrl above means this site does not need the chart's
# own outbound mTLS forward proxy
brokerProxy:
  enabled: false

portal:
  ingress:
    enabled: true

auth:
  existingSecret: my-dnpm-auth   # admin-password, system-client-secret, application-secret

authup:
  auth:
    existingSecret: my-dnpm-auth   # must match auth.existingSecret above
  server:
    ingress:
      enabled: true   # required whenever backend/portal ingress is enabled
      tls: true       # Authup types this as a boolean and cannot inherit
                      # global.dnpm.tls; a mismatch fails the render
```

## URL derivation: one hostname drives everything

Set `global.dnpm.hostname` (and `global.dnpm.tls`) once and the chart derives
every other URL from it:

- the backend's public API URL (`HATEOAS_HOST`), served under `<hostname>/api`
- the portal's public URL, served under `<hostname>/`
- Authup's public URL, served under `<hostname>/auth/`
- the portal's browser-facing API and Authup URLs, and the Authup origin
  appended to Authup's trusted origins so the portal's login round-trip works
  out of the box

`global.dnpm.tls` drives more than the scheme: `backend.ingress.tls` and
`portal.ingress.tls` are unset (`null`) by default and follow it, so an
`https://` node does not need the same boolean repeated per route. Pin either
one to `true`/`false` to diverge (`false` is right when TLS is terminated in
front of the ingress controller). Authup's own `server.ingress.tls` is the
one that cannot follow it: its chart types the value strictly as a boolean
and never tpl-renders it, so set it explicitly - the render fails if it
disagrees with this chart's routes.

Each derived URL has its own override for a site that does not put every
component behind one path on one hostname: `backend.publicUrl` and
`global.dnpm.portalPublicUrl` / `portal.apiUrl` / `portal.authupUrl`. Every
URL value, derived or explicit, is asserted to carry a `http://` or
`https://` scheme at render time, not only once some other template first
consumes it. Authup's own public URL has no override: it always derives from
`global.dnpm.*`, matching what this chart pre-wires into the subchart's own
`authup.server.publicUrl`.

### Putting the portal on its own hostname

The portal's public URL is `global.dnpm.portalPublicUrl`, under `global:` and
not under `portal:`, and that placement is load-bearing rather than
stylistic. Authup's trusted origins are pre-wired in this chart's
`values.yaml` but rendered in the SUBCHART's context, and Helm shares only
`global` values with a subchart. A portal origin kept outside `global`
therefore cannot reach `TRUSTED_ORIGINS`, Authup rejects the OAuth2 redirect
from it, and every login from the portal dead-ends - with no render error,
and no repair by hand either, because Authup re-asserts the `admin-console`
client's redirect URI from its trusted origins on every boot.

```yaml
global:
  dnpm:
    hostname: api.example.org          # backend /api and Authup /auth
    tls: true
    portalPublicUrl: https://portal.example.org
portal:
  ingress:
    enabled: true
    hostname: portal.example.org       # must be the host of portalPublicUrl
```

`TRUSTED_ORIGINS` then carries both origins. Setting only
`portal.ingress.hostname`, or the removed `portal.publicUrl`, fails the
render with a message naming the key to set.

Changing `backend.publicUrl` (or `global.dnpm.hostname`) later changes
`HATEOAS_HOST`: the broker and every peer must be told about the new address,
or the site becomes unreachable to them.

## Protecting the sub-APIs

`/api/{usecase}/peer2peer` and `/api/{usecase}/etl` carry no login mechanism
of their own. When `backend.ingress.enabled=true`, the chart fails closed:
an unprotected exposure mode is never the silent default.

| Sub-API | Value | Modes | Default | Notes |
|---|---|---|---|---|
| `/api/*/peer2peer` | `backend.peer2peer.exposure` | `mtls`, `public` | `mtls` | `mtls` requires `backend.peer2peer.clientCASecret` (the DNPM CA). Use `public` only when this API is reached exclusively through the polling module or Samply Beam. |
| `/api/*/etl` | `backend.etl.exposure` | `mtls`, `basicAuth`, `public` | `mtls` | `mtls` requires `backend.etl.clientCASecret`; `basicAuth` requires `backend.etl.basicAuthSecret` (htpasswd content). |

Choosing `mtls` or `basicAuth` without the matching secret value fails the
render rather than deploying an unprotected route. `backend.ingress.enabled=false`
takes both sub-APIs off the public internet entirely (fine for
`connector.type=peer2peer` peers reached over a private network, or a
polling-only node).

### Give an mTLS guard its own hostname

`backend.peer2peer.hostname` / `backend.etl.hostname` put the guarded sub-API
on its own FQDN, and that is the production shape for `exposure: mtls`, for
two reasons:

1. **Client-certificate scope.** With ingress-nginx the `auth-tls-*`
   annotations are compiled into the *server* block of the hostname they
   appear on, not into the single location. A guard sharing the portal's
   hostname can therefore make the whole host demand a client certificate.
   The compose deployment works around exactly this with a server-level
   `ssl_verify_client optional` plus a per-location `403`, which an Ingress
   object cannot express. This chart does not guess at controller semantics:
   verify on your own controller, or use a separate hostname, which is
   unambiguous everywhere. The chart prints the same warning in its NOTES
   whenever `mtls` is used without a separate hostname.
2. **Route ordering.** Which route wins between `/api` and the more specific
   guard path is controller behavior (ingress-nginx sorts locations
   longest-first). A separate hostname makes it structural rather than
   conventional.

A cosmetic third effect of sharing one hostname: every guard is its own
Ingress object and claims its own `<name>-tls` secret, so one hostname can
end up with three or four cert-manager orders. Point them at a single
certificate through `extraTls` if you keep them on one host.

## The Authup dependency

Authup is a required subchart dependency: there is no `authup.enabled` value
and no external-IdP alternative, since the portal and the backend cannot
function without an identity provider. The dependency requires
**authup/helm >= 0.2.2**. Cross-chart wiring travels only through
`global.dnpm.*` (Helm shares `global` values with a subchart's own render
context, and nothing else crosses that boundary); authup/helm 0.2.0 and
0.2.1 shipped a closed (`additionalProperties: false`) `global` values
schema that rejected the extra `dnpm` key outright, aborting the render on
every install. 0.2.2 reopened `global`.

The backend's in-cluster Authup URL is derived, not assumed: the Service name
follows Authup's own `fullname` rules (so a long release name, a release name
containing `authup`, `authup.nameOverride` and `authup.fullnameOverride` all
resolve correctly) and the port follows `authup.server.service.ports.http`.
`namespaceOverride` is the one thing that cannot be derived across the
boundary - Authup reads its own `authup.namespaceOverride`, so set both or
neither; a mismatch fails the render rather than splitting one release across
two namespaces.

### The permission/role model is established once, at backend boot

The api-gateway calls Authup once during startup to set up its permission and
role model. That call **never retries and never fails the process**: with
Authup unreachable at that moment the backend logs

```
StandaloneAuthupClient - Setting up permission/role model
StandaloneAuthupClient - Error(s) occurred setting up permission/role model
```

and then keeps serving. The pod stays Ready, `/peer2peer/status` keeps
answering 200, and every login is authorization-broken until something
restarts the pod. This is an upstream behavior of the application image, not
of the chart, and the api-gateway exposes no endpoint whose response differs
between the two states, so no readiness probe can express it.

What the chart does about it:

- `backend.waitForAuthup` (on by default) holds the backend behind an init
  container until Authup answers a **database-backed** request
  (`backend.waitForAuthup.path`, `/realms`) several times in a row. Authup's
  own `/` liveness endpoint is deliberately not used: with its database
  stopped, Authup still answers `200` on `/` and `500` on `/realms`.
- It cannot close the window: init containers do not re-run when the backend
  container itself restarts, and the api-gateway needs roughly 17 more
  seconds of JVM boot after the init container passes.

Recognize it with

```bash
kubectl logs deployment/<release>-dnpm-dip-backend | grep "permission/role model"
```

and recover with a restart, which is safe at any time because the setup is
idempotent:

```bash
kubectl rollout restart deployment/<release>-dnpm-dip-backend
```

## GitOps / ArgoCD

The generate-once-keep-forever behavior of empty credential values (the
Authup admin password, the system client secret, the backend's application
secret) relies on Helm's `lookup`, which is inert under `helm template` and
ArgoCD-style renders: every sync would apply a fresh random value, roll the
backend pod through its checksum annotation, and desync the stored Secret
from the live credential. When deploying via GitOps, always set explicit
values under `auth.*` or reference `auth.existingSecret` - the chart prints a
NOTES warning whenever generated credentials are in play.

## Maintainers

| Name | Email | Url |
| ---- | ------ | --- |
| tada5hi |  | <https://github.com/tada5hi> |

## Source Code

* <https://github.com/dnpm-dip/helm>
* <https://github.com/dnpm-dip/api-gateway>
* <https://github.com/dnpm-dip/portal>
* <https://github.com/dnpm-dip/deployment>

## Requirements

| Repository | Name | Version |
|------------|------|---------|
| oci://ghcr.io/authup/helm | authup | 0.2.2 |

## Values

| Key | Type | Default | Description |
|-----|------|---------|-------------|
| auth.adminPassword | string | `""` | Authup admin password ("" = generated once and kept across upgrades) |
| auth.applicationSecret | string | `""` | Play HTTP secret key signing the backend's session and CSRF cookies ("" = generated once). Never leave this to the image default: the Dockerfile's default is a fixed literal string, not a random value |
| auth.existingSecret | string | `""` | Existing Secret holding the keys below instead of the chart-managed one (tpl-rendered). The Authup subchart must point at the same Secret (authup.auth.existingSecret) |
| auth.secretKeys.adminPasswordKey | string | `"admin-password"` | Key holding the Authup admin password |
| auth.secretKeys.applicationSecretKey | string | `"application-secret"` | Key holding the Play HTTP secret key |
| auth.secretKeys.systemClientSecretKey | string | `"system-client-secret"` | Key holding the Authup system client secret |
| auth.systemClientSecret | string | `""` | Authup system client secret, used by the backend ("" = generated once) |
| authup | object | `{"adminConsole":{"enabled":false},"auth":{"existingSecret":"{{ .Release.Name }}-dnpm-auth","secretKeys":{},"systemClientEnabled":true},"server":{"ingress":{"annotations":{"nginx.ingress.kubernetes.io/proxy-buffer-size":"256k","nginx.ingress.kubernetes.io/rewrite-target":"/$2"},"enabled":false,"hostname":"{{ .Values.global.dnpm.hostname }}","path":"/auth(/|$)(.*)","pathType":"ImplementationSpecific","tls":false},"publicUrl":"{{ if .Values.global.dnpm.hostname }}{{ ternary \"https\" \"http\" .Values.global.dnpm.tls }}://{{ .Values.global.dnpm.hostname }}/auth/{{ end }}","trustedOrigins":["{{ if .Values.global.dnpm.hostname }}{{ ternary \"https\" \"http\" .Values.global.dnpm.tls }}://{{ .Values.global.dnpm.hostname }}{{ end }}","{{ $u := urlParse (.Values.global.dnpm.portalPublicUrl | default \"\") }}{{ if and $u.scheme $u.host }}{{ $u.scheme }}://{{ $u.host }}{{ else if .Values.global.dnpm.hostname }}{{ ternary \"https\" \"http\" .Values.global.dnpm.tls }}://{{ .Values.global.dnpm.hostname }}{{ end }}"]}}` | Values passed to the Authup subchart (https://github.com/authup/helm), an unconditional dependency of this chart (see Chart.yaml): the portal and the backend both authenticate against it, and there is no supported way to run this chart without it. The values below are the wiring this chart needs; everything the Authup chart offers can be set here as well.  There is deliberately no `enabled` key here, and setting one explicitly (`--set authup.enabled=...`, either value) fails the render: Authup/helm's own values.schema.json is `additionalProperties: false` at chart ROOT (global is open again as of 0.2.2, but root is not) and declares no `enabled` property, so merging one in fails Authup's own schema validation the moment the subchart renders, which is unconditional. See `.agents/references/authup-helm.md` for the full mechanism; that constraint still applies to any future attempt to reintroduce a toggle. |
| authup.adminConsole | object | `{"enabled":false}` | The DNPM portal is the console, so the Authup admin console stays off |
| authup.auth.existingSecret | string | `"{{ .Release.Name }}-dnpm-auth"` | Must name the same Secret as global.dnpm.auth.secretName |
| authup.auth.secretKeys | object | `{}` | Override Authup's own secret key names (e.g. systemClientSecretKey) if the shared Secret uses non-default keys. Empty by default: Authup's own "system-client-secret" default already matches auth.secretKeys.systemClientSecretKey below; set systemClientSecretKey here only to diverge from it deliberately, and the guard in validations.yaml will catch an accidental mismatch. |
| authup.auth.systemClientEnabled | bool | `true` | The backend authenticates as the built-in system client |
| authup.server.ingress.enabled | bool | `false` | Route /auth on the shared hostname to Authup |
| authup.server.ingress.tls | bool | `false` | Must be set to true together with global.dnpm.tls. Unlike the hostname above, this one cannot be derived: Authup's own schema types it strictly as a boolean and its chart never tpl-renders it, so a '{{ .Values.global.dnpm.tls }}' expression here is rejected as a string at schema-validation time. validations.yaml fails the render when this chart's own routes get TLS and Authup's does not, so the mismatch (an https:// /auth URL served by a plaintext route: a dead login) cannot ship silently |
| authup.server.publicUrl | string | `"{{ if .Values.global.dnpm.hostname }}{{ ternary \"https\" \"http\" .Values.global.dnpm.tls }}://{{ .Values.global.dnpm.hostname }}/auth/{{ end }}"` | Derived from global.dnpm.*, rendered in the subchart's own context (requires authup/helm >= 0.2.2, see global.dnpm's comment above) |
| authup.server.trustedOrigins | list | `["{{ if .Values.global.dnpm.hostname }}{{ ternary \"https\" \"http\" .Values.global.dnpm.tls }}://{{ .Values.global.dnpm.hostname }}{{ end }}","{{ $u := urlParse (.Values.global.dnpm.portalPublicUrl | default \"\") }}{{ if and $u.scheme $u.host }}{{ $u.scheme }}://{{ $u.host }}{{ else if .Values.global.dnpm.hostname }}{{ ternary \"https\" \"http\" .Values.global.dnpm.tls }}://{{ .Values.global.dnpm.hostname }}{{ end }}"]` | The portal's origin must be trusted or every login dead-ends. A list because Authup's schema types trustedOrigins strictly as an array even though it also documents comma-separated-string support; each element is tpl-rendered independently in the subchart's context. Two entries, because the portal does not have to share global.dnpm.hostname: the first is the shared hostname's origin, the second is global.dnpm.portalPublicUrl's origin, falling back to the first when no separate portal URL is set. The fallback (rather than an empty second entry) is deliberate: Authup joins the rendered list with commas after a uniq, so a duplicate collapses while an empty element would ship a trailing comma as an origin |
| backend.affinity | object | `{}` | Affinity (overrides the anti-affinity preset when set) |
| backend.args | list | `[]` | Override the container args |
| backend.command | list | `[]` | Override the container command |
| backend.config | object | `{}` | Extra environment variables rendered literally into the env ConfigMap. Note the distinction from backend.configFiles above, which holds raw file content for the three mounted config files, not environment variables |
| backend.configFiles | object | `{"configXml":"","logbackXml":"","productionConf":""}` | Raw overrides for the three mounted files. Note the distinction from backend.config below, which holds literal environment variables, not file content |
| backend.configFiles.configXml | string | `""` | Raw config.xml content, replacing the generated one ("" = generated) |
| backend.configFiles.logbackXml | string | `""` | Raw logback.xml content ("" = generated) |
| backend.configFiles.productionConf | string | `""` | Raw production.conf content ("" = generated) |
| backend.connector.broker.baseUrl | string | `""` | Broker base URL ("" = the in-chart forward proxy when enabled) |
| backend.connector.broker.updatePeriodMinutes | int | `30` | Minutes between peer list refreshes (0 = fetch once at boot) |
| backend.connector.peers | list | `[]` | Peers for connector.type=peer2peer: {id, name, baseUrl} entries |
| backend.connector.timeoutSeconds | string | `""` | Request timeout in seconds ("" = the application default of 10) |
| backend.connector.type | string | `"broker"` | Peer topology: broker (hub and spoke, the DNPM default) or peer2peer |
| backend.containerSecurityContext | object | `{"allowPrivilegeEscalation":false,"capabilities":{"drop":["ALL"]},"enabled":true,"readOnlyRootFilesystem":false,"runAsNonRoot":false,"runAsUser":0,"seccompProfile":{"type":"RuntimeDefault"}}` | Container security context. The api-gateway image runs as root (verified: `docker run --rm --entrypoint id ghcr.io/dnpm-dip/api-gateway:1.3.2` prints uid=0), so runAsNonRoot stays false: with runAsNonRoot=true and no runAsUser the kubelet refuses to start the container at all ("container has runAsNonRoot and image will run as root"). The hardening that does work is kept: no privilege escalation, all capabilities dropped, RuntimeDefault seccomp. readOnlyRootFilesystem is false: whether the image tolerates a read-only root is an open design item (DESIGN.md open item 3) |
| backend.customLivenessProbe | object | `{}` | Custom liveness probe |
| backend.customReadinessProbe | object | `{}` | Custom readiness probe |
| backend.customStartupProbe | object | `{}` | Custom startup probe overriding the structured one |
| backend.diagnosticMode.args | list | `["infinity"]` | Args overriding the container's args in diagnostic mode |
| backend.diagnosticMode.command | list | `["sleep"]` | Command overriding the container's command in diagnostic mode |
| backend.diagnosticMode.enabled | bool | `false` | Start the container with a sleep command and disable probes (debugging) |
| backend.disableRestartOnChanges | bool | `false` | Skip the rolling restart when the config or the secrets change |
| backend.etl.annotations | object | `{}` | Extra annotations for the ETL route |
| backend.etl.basicAuthSecret | string | `""` | Secret with htpasswd content for exposure=basicAuth |
| backend.etl.clientCASecret | string | `""` | Secret holding the CA certificate that signs the ETL client cert |
| backend.etl.exposure | string | `"mtls"` | How the unauthenticated /api/{usecase}/etl API is exposed: mtls, basicAuth or public. mtls on the SHARED hostname may make the whole host require a client certificate (see the block comment above); basicAuth is a per-location annotation and does not have that problem |
| backend.etl.hostname | string | `""` | Hostname for the ETL route ("" = the shared hostname). A dedicated FQDN is the recommended production shape for exposure=mtls |
| backend.existingConfigMap | string | `""` | Existing ConfigMap providing all three files, replacing the generated one |
| backend.extraEnvVars | list | `[]` | Extra environment variables for the backend container |
| backend.extraEnvVarsCM | string | `""` | Extra ConfigMap with environment variables (tpl-rendered name) |
| backend.extraEnvVarsSecret | string | `""` | Extra Secret with environment variables (tpl-rendered name) |
| backend.extraVolumeMounts | list | `[]` | Extra volume mounts (tpl-rendered) |
| backend.extraVolumes | list | `[]` | Extra volumes (tpl-rendered) |
| backend.federatedQueryUseCases | list | `[]` | Use cases with federated queries enabled, e.g. ["MTB", "RD"] |
| backend.hgnc.genesetUrl | string | `""` | URL of the HGNC complete gene set ("" = the broker proxy when enabled, otherwise the official HUGO URL) |
| backend.hostAliases | list | `[]` | Pod host aliases |
| backend.image.pullPolicy | string | `"IfNotPresent"` | Backend image pull policy |
| backend.image.registry | string | `"ghcr.io"` | Backend image registry |
| backend.image.repository | string | `"dnpm-dip/api-gateway"` | Backend image repository |
| backend.image.tag | string | `"1.3.2"` | Backend image tag |
| backend.ingress.annotations | object | `{"nginx.ingress.kubernetes.io/proxy-body-size":"0","nginx.ingress.kubernetes.io/proxy-buffer-size":"16k","nginx.ingress.kubernetes.io/proxy-read-timeout":"300","nginx.ingress.kubernetes.io/proxy-send-timeout":"300","nginx.ingress.kubernetes.io/rewrite-target":"/$2"}` | Ingress annotations (tpl-rendered). The defaults are ingress-nginx flavored: the rewrite strips /api, body-size 0 matches the compose setup's client_max_body_size for ETL uploads, and the timeouts cover federated queries |
| backend.ingress.certManager | bool | `false` | Request a cert-manager certificate (adds kubernetes.io/tls-acme) |
| backend.ingress.enabled | bool | `false` | Enable ingress for the backend's /api routes (also gates the peer2peer/etl sub-API guards below) |
| backend.ingress.extraHosts | list | `[]` | Extra hosts |
| backend.ingress.extraPaths | list | `[]` | Extra paths for the primary host |
| backend.ingress.extraRules | list | `[]` | Full custom rules (tpl-rendered; appended after the generated rules) |
| backend.ingress.extraTls | list | `[]` | Extra TLS entries |
| backend.ingress.hostname | string | `"{{ .Values.global.dnpm.hostname }}"` | Ingress hostname (tpl-rendered); defaults to global.dnpm.hostname |
| backend.ingress.ingressClassName | string | `""` | Ingress class name |
| backend.ingress.path | string | `"/api(/|$)(.*)"` | Ingress path. The /api prefix is stripped before the request reaches the backend, which serves at root |
| backend.ingress.pathType | string | `"ImplementationSpecific"` | Ingress path type |
| backend.ingress.tls | string | `nil` | Enable TLS for the hostname (secret <name>-tls unless extraTls overrides). null follows global.dnpm.tls, which is what every derived URL already uses; set true or false to pin it (false is the right explicit value when TLS is terminated in front of the ingress controller) |
| backend.initContainers | list | `[]` | Init containers (tpl-rendered) |
| backend.javaOpts | string | `"-XX:MaxRAMPercentage=50.0"` | JVM options, exported as the JAVA_OPTS env var (see the reserved-name guard in _backend-env.tpl: backend.config.JAVA_OPTS fails the render rather than silently losing to this value). The image bakes JAVA_OPTS=-Xmx2g (verified: `docker run --rm --entrypoint printenv ghcr.io/dnpm-dip/api-gateway:1.3.2 JAVA_OPTS`), a fixed 2GB heap that ignores backend.resources.limits.memory entirely. Set the limit below roughly 2.5Gi (the headroom a 2GB heap needs for metaspace, thread stacks, direct buffers, GC bookkeeping and the JVM itself) and the container OOM-kills before it finishes booting, no matter what the limit is: this OOM-kills production too, not only a small CI limit. -XX:MaxRAMPercentage sizes the heap as a share of the container's cgroup memory limit instead of a value baked in at image build time, so it tracks backend.resources.limits.memory. At the chart's own default (2Gi) this resolves to a 1Gi max heap. Verified against the image's actual entrypoint, not `java -version` (which never reads JAVA_OPTS - only the sbt-native-packager launch script the image's entrypoint.sh calls does): `docker run --rm -m 2g -e JAVA_OPTS="-XX:MaxRAMPercentage=50.0 -XX:+PrintFlagsFinal" --entrypoint /opt/bin/dnpm-dip-api-gateway ghcr.io/dnpm-dip/api-gateway:1.3.2 2>&1 | grep -i maxheapsize` prints `MaxHeapSize = 1073741824`, leaving about 1Gi of headroom. A later audit measured IDLE steady state (boot complete, zero records, no request ever sent) at 1.147GiB RSS under this 2Gi limit - higher than the boot+first- request figure this comment used to cite (1.03GiB), and well above the 512Mi requests.memory the chart shipped with (a Burstable pod running at more than 2x its own request). Independently reproduced by rerunning `docker run --rm -m 2g` with this same JAVA_OPTS and the chart's other default env and reading RSS from /proc/<pid>/status once the container reported healthy and RSS stopped climbing: 1.02-1.09GiB. backend.resources.requests.memory below is sized off the higher, audited figure |
| backend.lifecycleHooks | object | `{}` | Container lifecycle hooks |
| backend.livenessProbe.enabled | bool | `true` | Enable the liveness probe (GET /peer2peer/status, the image's own healthcheck) |
| backend.livenessProbe.failureThreshold | int | `3` |  |
| backend.livenessProbe.initialDelaySeconds | int | `0` |  |
| backend.livenessProbe.periodSeconds | int | `30` |  |
| backend.livenessProbe.successThreshold | int | `1` |  |
| backend.livenessProbe.timeoutSeconds | int | `5` |  |
| backend.logging.file.enabled | bool | `false` | Also write a rolling log file into the data volume. Off by default: in Kubernetes the console appender is what a log collector reads |
| backend.logging.file.maxHistory | int | `30` | Days of rolled files to keep |
| backend.logging.file.totalSizeCap | string | `"3GB"` | Total size cap for rolled files |
| backend.logging.level | string | `"INFO"` | Root log level |
| backend.networkPolicy.allowExternal | bool | `true` | Allow ingress from anywhere. When false, only the release's portal pods and the configured selectors may connect |
| backend.networkPolicy.allowExternalEgress | bool | `true` | Allow all egress |
| backend.networkPolicy.enabled | bool | `false` | Create a NetworkPolicy for the backend |
| backend.networkPolicy.extraEgress | list | `[]` | Extra egress rules |
| backend.networkPolicy.extraIngress | list | `[]` | Extra ingress rules |
| backend.networkPolicy.ingressNSMatchLabels | object | `{}` | Namespace labels allowed to connect when allowExternal is false |
| backend.networkPolicy.ingressPodMatchLabels | object | `{}` | Pod labels allowed to connect when allowExternal is false |
| backend.nodeSelector | object | `{}` | Node selector |
| backend.pdb.create | bool | `false` | Create a PodDisruptionBudget for the backend |
| backend.pdb.maxUnavailable | string | `""` | Maximum unavailable pods (defaults to 1 when both are empty) |
| backend.pdb.minAvailable | string | `""` | Minimum available pods |
| backend.peer2peer | object | `{"annotations":{},"clientCASecret":"","exposure":"mtls","hostname":""}` | Sub-API guards for the two unauthenticated APIs nested under /api. Which route wins for a path that matches both /api and a guard's more specific path is controller behavior: ingress-nginx sorts locations by descending path length, so the guard wins in practice, but that is a convention, not a guarantee.  A SEPARATE HOSTNAME (peer2peer.hostname / etl.hostname) IS THE PRODUCTION SHAPE, for a second reason beyond ordering: with ingress-nginx the auth-tls-* annotations are compiled into the SERVER block of the hostname they appear on, not into the single location. A guard on the shared hostname can therefore make the whole host demand a client certificate, including the portal. The compose deployment works around exactly this with a server-level `ssl_verify_client optional` plus a per-location 403, which an Ingress object cannot express. This chart does not guess at controller semantics: verify on your own controller, or give the guarded sub-API its own FQDN, which is unambiguous everywhere.  Cosmetic side effect of a shared hostname: each guard is its own Ingress object and claims its own "<name>-tls" secret, so one hostname can end up with three or four cert-manager orders. Point them at one certificate via extraTls, or use separate hostnames. |
| backend.peer2peer.annotations | object | `{}` | Extra annotations for the peer-to-peer route |
| backend.peer2peer.clientCASecret | string | `""` | Secret holding the DNPM CA certificate under ca.crt (required for mtls) |
| backend.peer2peer.exposure | string | `"mtls"` | How the unauthenticated /api/{usecase}/peer2peer API is exposed: mtls (a dedicated route requiring a client certificate) or public. mtls on the SHARED hostname may make the whole host require a client certificate (see the block comment above); set hostname below for the structurally safe shape |
| backend.peer2peer.hostname | string | `""` | Hostname for the peer-to-peer route ("" = the shared hostname). A dedicated FQDN is the recommended production shape for exposure=mtls |
| backend.persistence.accessModes | list | `["ReadWriteOnce"]` | Access modes |
| backend.persistence.acknowledgeEphemeral | bool | `false` | Run without a volume, accepting data loss on every restart |
| backend.persistence.enabled | bool | `true` | Persist /dnpm_data on a PersistentVolumeClaim |
| backend.persistence.existingClaim | string | `""` | Use an existing claim instead of creating one |
| backend.persistence.size | string | `"10Gi"` | Volume size |
| backend.persistence.storageClass | string | `""` | Storage class ("" = cluster default) |
| backend.play.allowedHosts | list | `[]` | Allowed Host headers ([] = the filter stays disabled, as behind a proxy) |
| backend.play.maxMemoryBuffer | string | `"2MB"` | Maximum in-memory request buffer (raise it for large ETL uploads) |
| backend.podAnnotations | object | `{}` | Pod annotations (tpl-rendered) |
| backend.podAntiAffinityPreset | string | `"soft"` | Pod anti-affinity preset: soft, hard or "" |
| backend.podLabels | object | `{}` | Pod labels (tpl-rendered) |
| backend.podSecurityContext | object | `{"enabled":true,"fsGroup":1000}` | Pod security context |
| backend.priorityClassName | string | `""` | Priority class name |
| backend.publicUrl | string | `""` | Public API URL ("" = <global.dnpm.hostname>/api). Must match what the broker knows about this site |
| backend.randomData.mtb | int | `-1` | Generate N random Molecular Tumor Board records in memory (-1 = off) |
| backend.randomData.rd | int | `-1` | Generate N random Rare Disease records in memory (-1 = off) |
| backend.readinessProbe.enabled | bool | `true` | Enable the readiness probe (GET /peer2peer/status, the image's own healthcheck) |
| backend.readinessProbe.failureThreshold | int | `3` |  |
| backend.readinessProbe.initialDelaySeconds | int | `0` |  |
| backend.readinessProbe.periodSeconds | int | `10` |  |
| backend.readinessProbe.successThreshold | int | `1` |  |
| backend.readinessProbe.timeoutSeconds | int | `5` |  |
| backend.replicaCount | int | `1` | Number of backend replicas. Only 1 is supported: the node keeps records, logs and the HGNC gene set on a ReadWriteOnce volume |
| backend.resources | object | `{"limits":{"memory":"2Gi"},"requests":{"cpu":"250m","memory":"1280Mi"}}` | Backend container resources. limits.memory must leave headroom above the heap backend.javaOpts computes for metaspace, thread stacks, direct buffers, GC structures and the JVM itself: the default -XX:MaxRAMPercentage=50.0 against this 2Gi limit resolves to a 1Gi max heap (see backend.javaOpts). requests.memory is set from the measured idle-boot RSS (1.147GiB, see backend.javaOpts above) plus about a 9% margin, so the pod requests close to what it actually uses instead of running Burstable at more than double its request; 2Gi still leaves roughly 700-900MiB of headroom above that measurement for real traffic |
| backend.route.annotations | object | `{}` | HTTPRoute annotations |
| backend.route.enabled | bool | `false` | Create a Gateway API HTTPRoute for the backend |
| backend.route.filters | list | `[{"type":"URLRewrite","urlRewrite":{"path":{"replacePrefixMatch":"/","type":"ReplacePrefixMatch"}}}]` | Rule filters (tpl-rendered). The default strips the matched prefix, because the api-gateway serves at root and the /api prefix only exists externally. A backend on its own hostname (matches PathPrefix "/") needs no rewrite and can set this to [] |
| backend.route.hostnames | list | `[]` | Route hostnames ([] = derived from backend.publicUrl / global.dnpm.hostname; only the host survives, a public-URL path is expressed by matches below) |
| backend.route.matches | list | `[{"path":{"type":"PathPrefix","value":"/api"}}]` | Rule matches (tpl-rendered). The default expresses the same /api prefix the Ingress path does: an empty list is the Gateway API's PathPrefix "/" catch-all, which would claim every request on the shared hostname (including the portal's). Change it together with filters below for a backend on its own hostname |
| backend.route.parentRefs | list | `[]` | Gateway parentRefs |
| backend.service.annotations | object | `{}` | Service annotations (tpl-rendered) |
| backend.service.clusterIP | string | `""` | Static cluster IP |
| backend.service.externalTrafficPolicy | string | `"Cluster"` | External traffic policy |
| backend.service.extraPorts | list | `[]` | Extra service ports |
| backend.service.loadBalancerIP | string | `""` | LoadBalancer IP |
| backend.service.loadBalancerSourceRanges | list | `[]` | LoadBalancer source ranges |
| backend.service.nodePorts.http | string | `""` | Node port ("" = auto-assign) |
| backend.service.ports.http | int | `9000` | Service HTTP port (the container port is fixed at 9000) |
| backend.service.sessionAffinity | string | `"None"` | Session affinity |
| backend.service.sessionAffinityConfig | object | `{}` | Session affinity config |
| backend.service.type | string | `"ClusterIP"` | Service type |
| backend.sidecars | list | `[]` | Sidecar containers (tpl-rendered) |
| backend.startupProbe.enabled | bool | `true` | Enable the startup probe. JVM boot, catalog loading and the first HGNC gene-set fetch all happen before the first response |
| backend.startupProbe.failureThreshold | int | `60` |  |
| backend.startupProbe.initialDelaySeconds | int | `5` |  |
| backend.startupProbe.periodSeconds | int | `5` |  |
| backend.startupProbe.successThreshold | int | `1` |  |
| backend.startupProbe.timeoutSeconds | int | `5` |  |
| backend.terminationGracePeriodSeconds | int | `30` | Pod termination grace period |
| backend.timezone | string | `"Europe/Berlin"` | Timezone for the backend's LocalDateTime values |
| backend.tolerations | list | `[]` | Tolerations |
| backend.topologySpreadConstraints | list | `[]` | Topology spread constraints (a missing labelSelector is filled with the pod's selector labels) |
| backend.waitForAuthup.enabled | bool | `true` | Block the backend container behind an init container that polls Authup before it starts. The api-gateway's StandaloneAuthupClient establishes the permission/role model in one eager call during Guice provisioning, and that call is made EXACTLY ONCE: unlike peer discovery and the HGNC fetch (both of which log "retrying in 15 s"), it never retries, and it does not fail the process either. Measured against the image with Authup unreachable at boot: the pod logs "Setting up permission/role model" then "ERROR Error(s) occurred setting up permission/role model", keeps serving, and stays healthy (`docker inspect`: running, healthy, 0 restarts) with every login authorization-broken until something restarts it. This init container narrows the race a fresh install always runs (backend and Authup start together); it cannot close it, because init containers do not re-run when the backend container itself restarts, and the api-gateway needs roughly 17 more seconds of JVM boot after the init container passes. See NOTES.txt and DESIGN.md open item 5 for recognizing and recovering from the broken state. The wait container reuses the backend's own image (it already ships curl: its own Dockerfile HEALTHCHECK runs curl against itself) so this adds no image to pull. Authup is always this release's own subchart, deployed alongside the backend on every install, so this race is always in play; there is no externally managed IdP case where it would be safe to turn off. |
| backend.waitForAuthup.intervalSeconds | int | `5` | Seconds between polling attempts |
| backend.waitForAuthup.path | string | `"/realms"` | Path polled on the Authup server, appended to its in-cluster URL. It must be a DATABASE-BACKED read, not a liveness endpoint: measured against authup 1.0.0-beta.62 with its PostgreSQL stopped, "GET /" (what Authup's own chart probes, so what its Service readiness means) still answers 200 while "GET /realms" answers 500. Waiting on "/" would release the backend into an Authup that cannot serve a single query, which is the same dead end as not waiting at all. /realms is unauthenticated and returns the realm list |
| backend.waitForAuthup.requestTimeoutSeconds | int | `5` | Per-attempt timeout in seconds. Without it a hung Authup (its connection pool exhausted, TCP still accepting) blocks a single curl forever and the loop never reaches its next attempt |
| backend.waitForAuthup.successThreshold | int | `3` | Consecutive successful checks required before the backend starts. More than one because a single success can catch an Authup that is only momentarily up (a rolling upgrade rolls both Deployments at once), and the backend's one-shot Authup call happens ~17s later |
| backend.waitForAuthup.timeoutSeconds | int | `300` | Give up and fail the pod after roughly this many seconds of FAILED polling (real elapsed time, checked only after a failed attempt), rather than hanging until the Helm/kubectl install timeout. A streak of successes is never cut short by this, however long it takes to reach successThreshold: a healthy Authup can never be rejected by an unlucky combination of this, intervalSeconds and successThreshold. Worst-case overshoot past this value is bounded by one more requestTimeoutSeconds |
| brokerProxy.affinity | object | `{}` | Affinity (overrides the anti-affinity preset when set) |
| brokerProxy.containerSecurityContext | object | `{"allowPrivilegeEscalation":false,"capabilities":{"add":["CHOWN","SETUID","SETGID"],"drop":["ALL"]},"enabled":true,"readOnlyRootFilesystem":false,"runAsNonRoot":false,"runAsUser":0,"seccompProfile":{"type":"RuntimeDefault"}}` | Container security context. The nginx image runs as root and does not merely prefer to: started as uid 101 (the image's built-in "nginx" user) with this chart's own rendered config it exits immediately with `mkdir() "/var/cache/nginx/client_temp" failed (13: Permission denied)`, because only the master process's own directories are root-owned. Verified by running the image, not by reading it. Running as root keeps the unprivileged worker processes the image's nginx.conf already declares. CHOWN, SETUID and SETGID are added back on top of `drop: ["ALL"]` because the master process needs them to hand the workers off to the image's own "nginx" user (uid 101): it chowns `/var/cache/nginx/*_temp` to that uid (CHOWN) and then each worker calls setuid()/setgid() to drop into it (SETUID, SETGID). Without all three the master either fails at startup (`chown(...) failed (1: Operation not permitted)`) or every worker dies immediately with "exited with fatal code 2 and cannot be respawned". Verified by running the image with exactly this capability set, not by reading it. |
| brokerProxy.disableRestartOnChanges | bool | `false` | Skip the rolling restart when the config or certificate changes |
| brokerProxy.enabled | bool | `true` | Deploy the outbound proxy that handles client-certificate mTLS to the DNPM broker. Needed for the broker connector unless backend.connector.broker.baseUrl points at your own egress proxy. With no certificate configured in brokerProxy.tls (the default), the proxy still deploys and starts, but outbound mTLS is disabled and the broker link will not authenticate until brokerProxy.tls.existingSecret or clientCert/clientKey/caChain are set - see NOTES.txt after install |
| brokerProxy.extraVolumeMounts | list | `[]` | Extra volume mounts (tpl-rendered) |
| brokerProxy.extraVolumes | list | `[]` | Extra volumes (tpl-rendered) |
| brokerProxy.hostAliases | list | `[]` | Pod host aliases |
| brokerProxy.image.pullPolicy | string | `"IfNotPresent"` | Proxy image pull policy |
| brokerProxy.image.registry | string | `"docker.io"` | Proxy image registry |
| brokerProxy.image.repository | string | `"nginx"` | Proxy image repository |
| brokerProxy.image.tag | string | `"1.31-alpine"` | Proxy image tag |
| brokerProxy.nodeSelector | object | `{}` | Node selector |
| brokerProxy.pdb.create | bool | `false` | Create a PodDisruptionBudget for the broker proxy |
| brokerProxy.pdb.maxUnavailable | string | `""` | Maximum unavailable pods (defaults to 1 when both are empty) |
| brokerProxy.pdb.minAvailable | string | `""` | Minimum available pods |
| brokerProxy.podAnnotations | object | `{}` | Pod annotations (tpl-rendered) |
| brokerProxy.podAntiAffinityPreset | string | `"soft"` | Pod anti-affinity preset: soft, hard or "" |
| brokerProxy.podLabels | object | `{}` | Pod labels (tpl-rendered) |
| brokerProxy.podSecurityContext | object | `{"enabled":true,"fsGroup":1000}` | Pod security context |
| brokerProxy.priorityClassName | string | `""` | Priority class name |
| brokerProxy.queue.enabled | bool | `false` | Expose /queueserver/, the proxy path the polling module reads from |
| brokerProxy.queue.host | string | `""` | Virtual queue host at the broker, e.g. "ukt.queue.dnpm.de" |
| brokerProxy.replicaCount | int | `1` | Number of broker proxy replicas |
| brokerProxy.resolver | string | `"kube-dns.kube-system.svc.cluster.local"` | DNS resolver for the dynamic upstream lookup. Mandatory, not optional: the config resolves the broker through `proxy_pass $upstream` (see DESIGN.md 3.8 for why the dynamic form is used), and nginx never falls back to /etc/resolv.conf for a variable upstream - without a resolver every proxied request fails with "no resolver defined to resolve ...". The default is the in-cluster DNS Service; "" omits the directive, which is only correct if the upstream is a literal IP |
| brokerProxy.resources | object | `{"limits":{"memory":"128Mi"},"requests":{"cpu":"50m","memory":"64Mi"}}` | Proxy container resources. Verified by running nginx:1.31-alpine with this chart's own rendered default.conf (both with and without client certificate material): idle RSS across the master plus every worker process was about 11-12MiB (`nginx -g "worker_processes auto;"` spawns one worker per visible CPU, so a node with far more cores than the CI host used here would use somewhat more; comfortably still fits requests.memory below at any realistic core count, since idle workers mostly share pages) |
| brokerProxy.service.annotations | object | `{}` | Service annotations (tpl-rendered) |
| brokerProxy.service.clusterIP | string | `""` | Static cluster IP |
| brokerProxy.service.type | string | `"ClusterIP"` | Service type |
| brokerProxy.terminationGracePeriodSeconds | int | `30` | Pod termination grace period |
| brokerProxy.tls.caChain | string | `""` | Certificate chain verifying the broker's server certificate (PEM) |
| brokerProxy.tls.clientCert | string | `""` | Client certificate (PEM) issued by the DNPM CA |
| brokerProxy.tls.clientKey | string | `""` | Client certificate key (PEM) |
| brokerProxy.tls.existingSecret | string | `""` | Existing Secret with the client certificate material. Keys: tls.crt, tls.key and ca-chain.pem. All three of existingSecret, clientCert/clientKey/caChain unset is a valid, deliberately degraded state: the proxy starts without mTLS rather than failing to render (see validations.yaml "Broker forward proxy"). Setting SOME but not all of clientCert/clientKey/caChain is a render error, not a degraded state |
| brokerProxy.tolerations | list | `[]` | Tolerations |
| brokerProxy.upstream | string | `"https://dnpm.medizin.uni-tuebingen.de"` | Broker base URL the proxy forwards to |
| commonAnnotations | object | `{}` | Annotations added to every rendered object |
| commonLabels | object | `{}` | Labels added to every rendered object |
| extraDeploy | list | `[]` | Extra objects to deploy alongside the release (tpl-rendered) |
| fullnameOverride | string | `""` | Override the fully qualified release name |
| global | object | `{"defaultStorageClass":"","dnpm":{"auth":{"secretName":"{{ .Release.Name }}-dnpm-auth"},"hostname":"","portalPublicUrl":"","tls":false},"imagePullSecrets":[],"imageRegistry":""}` | Global values shared with subcharts |
| global.defaultStorageClass | string | `""` | Global default storage class for persistent volumes. Named to match the Authup subchart's own global.defaultStorageClass so setting it here also applies to Authup's built-in PostgreSQL/MySQL/Valkey PVCs. |
| global.dnpm | object | `{"auth":{"secretName":"{{ .Release.Name }}-dnpm-auth"},"hostname":"","portalPublicUrl":"","tls":false}` | Cross-chart DNPM:DIP settings, read by this chart's own URL derivation (backend/portal) and by the Authup wiring below. Must live under global: Helm only shares global values with subcharts, and the Authup subchart's server.publicUrl/trustedOrigins/ingress.hostname below are tpl-rendered in ITS OWN context, so they can only see this data if it arrives via global. Requires authup/helm >= 0.2.2: 0.2.0 and 0.2.1 shipped a closed (additionalProperties: false) global schema node that rejected this key outright, aborting the render on every install (Authup is an unconditional subchart dependency, so it always renders). |
| global.dnpm.auth.secretName | string | `"{{ .Release.Name }}-dnpm-auth"` | Name of the Secret holding the Authup admin password and system client secret. Rendered as a template on both sides: this chart creates it, the Authup subchart reads it through authup.auth.existingSecret. Overriding it here means overriding authup.auth.existingSecret too. |
| global.dnpm.hostname | string | `""` | Public hostname of the node, shared by every route ("" = no ingress) |
| global.dnpm.portalPublicUrl | string | `""` | Public portal URL when the portal is fronted on its own hostname ("" = derived from hostname above). Lives under global, not under portal:, because Authup's trusted origins are pre-wired below and rendered in the SUBCHART's context, which sees global values and nothing else: a portal origin the subchart cannot read is a portal origin that never reaches TRUSTED_ORIGINS, and an untrusted portal origin is a dead login with no render error. Must be a literal URL with a scheme (the Authup wiring uses it verbatim, without a second tpl pass), and setting it does not create the route: set portal.ingress.hostname (or portal.route.hostnames) to the same host. |
| global.dnpm.tls | bool | `false` | Serve the public hostname over https |
| global.imagePullSecrets | list | `[]` | Global image pull secrets |
| global.imageRegistry | string | `""` | Global image registry override |
| nameOverride | string | `""` | Override the chart name |
| namespaceOverride | string | `""` | Override the release namespace |
| polling.affinity | object | `{}` | Affinity |
| polling.connectionTimeout | int | `120` | Connection timeout in seconds |
| polling.containerSecurityContext | object | `{"allowPrivilegeEscalation":false,"capabilities":{"drop":["ALL"]},"enabled":true,"readOnlyRootFilesystem":false,"runAsNonRoot":false,"runAsUser":0,"seccompProfile":{"type":"RuntimeDefault"}}` | Container security context. The polling module image runs as root (verified: `docker run --rm --entrypoint id ghcr.io/dnpm-dip/http-polling-module:1.2.0` prints uid=0), so runAsNonRoot stays false for the same reason as the backend's above |
| polling.disableRestartOnChanges | bool | `false` | Skip the rolling restart when config.properties changes |
| polling.enabled | bool | `false` | Deploy the HttpPollingModule, which pulls peer-to-peer requests from the broker's queue instead of accepting inbound connections. Requires brokerProxy.enabled and brokerProxy.queue.enabled: the module's target is the broker proxy's intake listener, not the backend directly (see DESIGN.md 3.9) |
| polling.image.pullPolicy | string | `"IfNotPresent"` | Polling module image pull policy |
| polling.image.registry | string | `"ghcr.io"` | Polling module image registry |
| polling.image.repository | string | `"dnpm-dip/http-polling-module"` | Polling module image repository |
| polling.image.tag | string | `"1.2.0"` | Polling module image tag |
| polling.nodeSelector | object | `{}` | Node selector |
| polling.podAnnotations | object | `{}` | Pod annotations (tpl-rendered) |
| polling.podLabels | object | `{}` | Pod labels (tpl-rendered) |
| polling.podSecurityContext | object | `{"enabled":true,"fsGroup":1000}` | Pod security context |
| polling.queueWaitingTime | int | `30` | Seconds to wait in the queue for a request |
| polling.resources | object | `{"limits":{"memory":"256Mi"},"requests":{"cpu":"50m","memory":"128Mi"}}` | Polling module container resources. Verified by running the image (`docker run --rm -m 256m ghcr.io/dnpm-dip/http-polling-module:1.2.0` with its config.properties mounted, no heap flags - the image sets none): idle RSS settled around 86-108MiB, under requests.memory below |
| polling.timeoutOnFail | int | `20` | Seconds to wait after a failed poll |
| polling.tolerations | list | `[]` | Tolerations |
| portal.affinity | object | `{}` | Affinity (overrides the anti-affinity preset when set) |
| portal.apiUrl | string | `""` | Browser-facing API URL ("" = the derived API URL). Must be reachable from the user's browser, never a cluster-internal name |
| portal.args | list | `[]` | Override the container args |
| portal.authupClientId | string | `"admin-console"` | OAuth2 client the portal logs in with |
| portal.authupRealmId | string | `"master"` | Realm owning that client |
| portal.authupUrl | string | `""` | Browser-facing Authup URL ("" = derived) |
| portal.autoscaling.hpa.enabled | bool | `false` | Enable HPA for the portal (the portal is stateless and scales freely) |
| portal.autoscaling.hpa.maxReplicas | int | `5` | Maximum replicas |
| portal.autoscaling.hpa.minReplicas | int | `2` | Minimum replicas |
| portal.autoscaling.hpa.targetCPU | int | `75` | Target CPU utilization percentage |
| portal.autoscaling.hpa.targetMemory | string | `""` | Target memory utilization percentage |
| portal.command | list | `[]` | Override the container command |
| portal.config | object | `{}` | Extra environment variables rendered literally into the env ConfigMap. Colliding with a first-class NUXT_* env name (see _portal-env.tpl) fails the render |
| portal.containerSecurityContext | object | `{"allowPrivilegeEscalation":false,"capabilities":{"drop":["ALL"]},"enabled":true,"readOnlyRootFilesystem":false,"runAsNonRoot":false,"runAsUser":0,"seccompProfile":{"type":"RuntimeDefault"}}` | Container security context. The portal image runs as root (verified: `docker run --rm --entrypoint id ghcr.io/dnpm-dip/portal:1.35.0` prints uid=0), so runAsNonRoot stays false for the same reason as the backend's above. readOnlyRootFilesystem is false: whether the image tolerates a read-only root is an open design item (DESIGN.md open item 3) |
| portal.customLivenessProbe | object | `{}` | Custom liveness probe |
| portal.customReadinessProbe | object | `{}` | Custom readiness probe |
| portal.customStartupProbe | object | `{}` | Custom startup probe overriding the structured one |
| portal.diagnosticMode.args | list | `["infinity"]` | Args overriding the container's args in diagnostic mode |
| portal.diagnosticMode.command | list | `["sleep"]` | Command overriding the container's command in diagnostic mode |
| portal.diagnosticMode.enabled | bool | `false` | Start the container with a sleep command and disable probes (debugging) |
| portal.disableRestartOnChanges | bool | `false` | Skip the rolling restart when the config changes |
| portal.enabled | bool | `true` | Deploy the portal UI (false = an API-only node) |
| portal.extraEnvVars | list | `[]` | Extra environment variables for the portal container |
| portal.extraEnvVarsCM | string | `""` | Extra ConfigMap with environment variables (tpl-rendered name) |
| portal.extraEnvVarsSecret | string | `""` | Extra Secret with environment variables (tpl-rendered name) |
| portal.extraVolumeMounts | list | `[]` | Extra volume mounts (tpl-rendered) |
| portal.extraVolumes | list | `[]` | Extra volumes (tpl-rendered) |
| portal.hostAliases | list | `[]` | Pod host aliases |
| portal.image.pullPolicy | string | `"IfNotPresent"` | Portal image pull policy |
| portal.image.registry | string | `"ghcr.io"` | Portal image registry |
| portal.image.repository | string | `"dnpm-dip/portal"` | Portal image repository |
| portal.image.tag | string | `"1.35.0"` | Portal image tag |
| portal.ingress.annotations | object | `{}` | Ingress annotations (tpl-rendered) |
| portal.ingress.certManager | bool | `false` | Request a cert-manager certificate (adds kubernetes.io/tls-acme) |
| portal.ingress.enabled | bool | `false` | Enable ingress for the portal |
| portal.ingress.extraHosts | list | `[]` | Extra hosts |
| portal.ingress.extraPaths | list | `[]` | Extra paths for the primary host |
| portal.ingress.extraRules | list | `[]` | Full custom rules (tpl-rendered; appended after the generated rules) |
| portal.ingress.extraTls | list | `[]` | Extra TLS entries |
| portal.ingress.hostname | string | `"{{ .Values.global.dnpm.hostname }}"` | Ingress hostname (tpl-rendered); defaults to global.dnpm.hostname |
| portal.ingress.ingressClassName | string | `""` | Ingress class name |
| portal.ingress.path | string | `"/"` | Ingress path |
| portal.ingress.pathType | string | `"Prefix"` | Ingress path type |
| portal.ingress.tls | string | `nil` | Enable TLS for the hostname (secret <name>-tls unless extraTls overrides). null follows global.dnpm.tls; set true or false to pin it |
| portal.initContainers | list | `[]` | Init containers (tpl-rendered) |
| portal.internalApiUrl | string | `""` | Server-side (SSR) API URL ("" = the in-cluster backend Service) |
| portal.internalAuthupUrl | string | `""` | Server-side (SSR) Authup URL ("" = the in-cluster Authup Service) |
| portal.lifecycleHooks | object | `{}` | Container lifecycle hooks |
| portal.livenessProbe.enabled | bool | `true` | Enable the liveness probe |
| portal.livenessProbe.failureThreshold | int | `3` |  |
| portal.livenessProbe.initialDelaySeconds | int | `0` |  |
| portal.livenessProbe.periodSeconds | int | `30` |  |
| portal.livenessProbe.successThreshold | int | `1` |  |
| portal.livenessProbe.timeoutSeconds | int | `5` |  |
| portal.networkPolicy.allowExternal | bool | `true` | Allow ingress from anywhere |
| portal.networkPolicy.allowExternalEgress | bool | `true` | Allow all egress |
| portal.networkPolicy.enabled | bool | `false` | Create a NetworkPolicy for the portal |
| portal.networkPolicy.extraEgress | list | `[]` | Extra egress rules |
| portal.networkPolicy.extraIngress | list | `[]` | Extra ingress rules |
| portal.networkPolicy.ingressNSMatchLabels | object | `{}` | Namespace labels allowed to connect when allowExternal is false |
| portal.networkPolicy.ingressPodMatchLabels | object | `{}` | Pod labels allowed to connect when allowExternal is false |
| portal.nodeSelector | object | `{}` | Node selector |
| portal.pdb.create | bool | `false` | Create a PodDisruptionBudget for the portal |
| portal.pdb.maxUnavailable | string | `""` | Maximum unavailable pods (defaults to 1 when both are empty) |
| portal.pdb.minAvailable | string | `""` | Minimum available pods |
| portal.podAnnotations | object | `{}` | Pod annotations (tpl-rendered) |
| portal.podAntiAffinityPreset | string | `"soft"` | Pod anti-affinity preset: soft, hard or "" |
| portal.podLabels | object | `{}` | Pod labels (tpl-rendered) |
| portal.podSecurityContext | object | `{"enabled":true,"fsGroup":1000}` | Pod security context |
| portal.priorityClassName | string | `""` | Priority class name |
| portal.publicUrl | string | `""` | MOVED to global.dnpm.portalPublicUrl. Kept declared so a values file that still sets it gets a named render failure (validations.yaml) instead of a silently ignored value; leave it empty |
| portal.readinessProbe.enabled | bool | `true` | Enable the readiness probe |
| portal.readinessProbe.failureThreshold | int | `3` |  |
| portal.readinessProbe.initialDelaySeconds | int | `0` |  |
| portal.readinessProbe.periodSeconds | int | `10` |  |
| portal.readinessProbe.successThreshold | int | `1` |  |
| portal.readinessProbe.timeoutSeconds | int | `5` |  |
| portal.replicaCount | int | `1` | Number of portal replicas (stateless, scale freely) |
| portal.resources | object | `{"limits":{"memory":"512Mi"},"requests":{"cpu":"100m","memory":"256Mi"}}` | Portal container resources. Verified by running the image (`docker run --rm -m 512m -e NUXT_API_URL=... ghcr.io/dnpm-dip/portal:1.35.0`, RSS read from the container's cgroup after it settled): steady-state idle RSS is about 101-110MiB, comfortably under requests.memory below |
| portal.route.annotations | object | `{}` | HTTPRoute annotations |
| portal.route.enabled | bool | `false` | Create a Gateway API HTTPRoute for the portal |
| portal.route.filters | list | `[]` | Rule filters (tpl-rendered), e.g. a URLRewrite stripping a sub-path |
| portal.route.hostnames | list | `[]` | Route hostnames ([] = derived from global.dnpm.portalPublicUrl / global.dnpm.hostname; only the host survives, a public-URL path is expressed by matches below) |
| portal.route.matches | list | `[]` | Rule matches (tpl-rendered). [] is the Gateway API's PathPrefix "/" catch-all, which is correct for the portal: it serves the site root and the backend's route claims the more specific /api prefix. A portal under a sub-path needs its own matches plus a stripping filter |
| portal.route.parentRefs | list | `[]` | Gateway parentRefs |
| portal.service.annotations | object | `{}` | Service annotations (tpl-rendered) |
| portal.service.clusterIP | string | `""` | Static cluster IP |
| portal.service.externalTrafficPolicy | string | `"Cluster"` | External traffic policy |
| portal.service.extraPorts | list | `[]` | Extra service ports |
| portal.service.loadBalancerIP | string | `""` | LoadBalancer IP |
| portal.service.loadBalancerSourceRanges | list | `[]` | LoadBalancer source ranges |
| portal.service.nodePorts.http | string | `""` | Node port ("" = auto-assign) |
| portal.service.ports.http | int | `3000` | Service HTTP port (the container port is fixed at 3000) |
| portal.service.sessionAffinity | string | `"None"` | Session affinity |
| portal.service.sessionAffinityConfig | object | `{}` | Session affinity config |
| portal.service.type | string | `"ClusterIP"` | Service type |
| portal.sidecars | list | `[]` | Sidecar containers (tpl-rendered) |
| portal.startupProbe.enabled | bool | `true` | Enable the startup probe |
| portal.startupProbe.failureThreshold | int | `24` |  |
| portal.startupProbe.initialDelaySeconds | int | `5` |  |
| portal.startupProbe.periodSeconds | int | `5` |  |
| portal.startupProbe.successThreshold | int | `1` |  |
| portal.startupProbe.timeoutSeconds | int | `5` |  |
| portal.terminationGracePeriodSeconds | int | `30` | Pod termination grace period |
| portal.tolerations | list | `[]` | Tolerations |
| portal.topologySpreadConstraints | list | `[]` | Topology spread constraints (a missing labelSelector is filled with the pod's selector labels) |
| serviceAccount.annotations | object | `{}` | ServiceAccount annotations |
| serviceAccount.automountServiceAccountToken | bool | `false` | Mount the API token into the pods |
| serviceAccount.create | bool | `true` | Create a ServiceAccount for the workloads |
| serviceAccount.name | string | `""` | ServiceAccount name ("" = generated from the release name) |
| site.id | string | `""` | Site identifier as registered with the DNPM broker, e.g. "UKT" |
| site.name | string | `""` | Human readable site name, e.g. "Tuebingen" |
