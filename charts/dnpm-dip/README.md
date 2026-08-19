# dnpm-dip

![Version: 0.1.0](https://img.shields.io/badge/Version-0.1.0-informational?style=flat-square) ![Type: application](https://img.shields.io/badge/Type-application-informational?style=flat-square) ![AppVersion: 1.3.2](https://img.shields.io/badge/AppVersion-1.3.2-informational?style=flat-square)

DNPM:DIP node - API gateway, portal and the plumbing that connects a site to the DNPM broker

**Homepage:** <https://github.com/dnpm-dip>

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
| authup | object | `{"adminConsole":{"enabled":false},"auth":{"existingSecret":"{{ .Release.Name }}-dnpm-auth","secretKeys":{},"systemClientEnabled":true},"server":{"ingress":{"annotations":{"nginx.ingress.kubernetes.io/proxy-buffer-size":"256k","nginx.ingress.kubernetes.io/rewrite-target":"/$2"},"enabled":false,"hostname":"{{ .Values.global.dnpm.hostname }}","path":"/auth(/|$)(.*)","pathType":"ImplementationSpecific"},"publicUrl":"{{ if .Values.global.dnpm.hostname }}{{ ternary \"https\" \"http\" .Values.global.dnpm.tls }}://{{ .Values.global.dnpm.hostname }}/auth/{{ end }}","trustedOrigins":["{{ if .Values.global.dnpm.hostname }}{{ ternary \"https\" \"http\" .Values.global.dnpm.tls }}://{{ .Values.global.dnpm.hostname }}{{ end }}"]}}` | Values passed to the Authup subchart (https://github.com/authup/helm). The values below are the wiring this chart needs; everything the Authup chart offers can be set here as well.  NOTE on `enabled`: deliberately NOT declared with a default value here. Authup/helm's own values.schema.json is `additionalProperties: false` at chart ROOT (global is open again as of 0.2.2, but root is not), so an `enabled: true` key merged into the subchart's own values (exactly what Chart.yaml's `condition: authup.enabled` needs present to gate rendering) fails Authup's schema validation the moment the subchart actually renders. Helm treats an unresolved condition path as "included" by default, so omitting the key here still deploys Authup by default; set `--set authup.enabled=false` to disable it (this chart's own templates read the value through the dnpm.authup.enabled helper in _authup.tpl, which never spells out a direct dotted reference to this key, so it does not create a values-coverage false positive for a key this chart intentionally never defaults). Explicitly setting `authup.enabled=true` re-triggers the same upstream schema conflict; leave it unset to get the (equivalent) default. |
| authup.adminConsole | object | `{"enabled":false}` | The DNPM portal is the console, so the Authup admin console stays off |
| authup.auth.existingSecret | string | `"{{ .Release.Name }}-dnpm-auth"` | Must name the same Secret as global.dnpm.auth.secretName |
| authup.auth.secretKeys | object | `{}` | Override Authup's own secret key names (e.g. systemClientSecretKey) if the shared Secret uses non-default keys. Empty by default: Authup's own "system-client-secret" default already matches auth.secretKeys.systemClientSecretKey below; set systemClientSecretKey here only to diverge from it deliberately, and the guard in validations.yaml will catch an accidental mismatch. |
| authup.auth.systemClientEnabled | bool | `true` | The backend authenticates as the built-in system client |
| authup.server.ingress.enabled | bool | `false` | Route /auth on the shared hostname to Authup |
| authup.server.publicUrl | string | `"{{ if .Values.global.dnpm.hostname }}{{ ternary \"https\" \"http\" .Values.global.dnpm.tls }}://{{ .Values.global.dnpm.hostname }}/auth/{{ end }}"` | Derived from global.dnpm.*, rendered in the subchart's own context (requires authup/helm >= 0.2.2, see global.dnpm's comment above) |
| authup.server.trustedOrigins | list | `["{{ if .Values.global.dnpm.hostname }}{{ ternary \"https\" \"http\" .Values.global.dnpm.tls }}://{{ .Values.global.dnpm.hostname }}{{ end }}"]` | The portal's origin must be trusted or every login dead-ends. A list because Authup's schema types trustedOrigins strictly as an array even though it also documents comma-separated-string support; each element is tpl-rendered independently in the subchart's context. |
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
| backend.containerSecurityContext | object | `{"allowPrivilegeEscalation":false,"capabilities":{"drop":["ALL"]},"enabled":true,"readOnlyRootFilesystem":false,"runAsNonRoot":true,"seccompProfile":{"type":"RuntimeDefault"}}` | Container security context. readOnlyRootFilesystem defaults to false: whether the api-gateway image tolerates a read-only root is an open design item, to be settled against the real image (DESIGN.md open item 3) |
| backend.customLivenessProbe | object | `{}` | Custom liveness probe |
| backend.customReadinessProbe | object | `{}` | Custom readiness probe |
| backend.customStartupProbe | object | `{}` | Custom startup probe overriding the structured one |
| backend.diagnosticMode.args | list | `["infinity"]` | Args overriding the container's args in diagnostic mode |
| backend.diagnosticMode.command | list | `["sleep"]` | Command overriding the container's command in diagnostic mode |
| backend.diagnosticMode.enabled | bool | `false` | Start the container with a sleep command and disable probes (debugging) |
| backend.disableRestartOnChanges | bool | `false` | Skip the rolling restart when the config or the secrets change |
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
| backend.initContainers | list | `[]` | Init containers (tpl-rendered) |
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
| backend.resources | object | `{"limits":{"memory":"2Gi"},"requests":{"cpu":"250m","memory":"512Mi"}}` | Backend container resources |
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
| brokerProxy.enabled | bool | `true` | Deploy the in-chart broker forward proxy. Task 11 owns the rest of this section (image, TLS, ports) |
| commonAnnotations | object | `{}` | Annotations added to every rendered object |
| commonLabels | object | `{}` | Labels added to every rendered object |
| externalAuthup.clientId | string | `"system"` | OAuth2 client the backend authenticates as |
| externalAuthup.existingSecret | string | `""` | Existing Secret holding the client secret ("" = the shared auth Secret) |
| externalAuthup.existingSecretKey | string | `"system-client-secret"` | Key inside that Secret |
| externalAuthup.internalUrl | string | `""` | In-cluster Authup URL for the backend and the portal's SSR side. "" = derived from the subchart's own Service when authup.enabled=true, or from externalAuthup.url (falling back to the derived public URL) when authup.enabled=false and no in-cluster address is reachable otherwise. |
| externalAuthup.url | string | `""` | Browser-facing Authup URL when authup.enabled=false (tpl-rendered) |
| extraDeploy | list | `[]` | Extra objects to deploy alongside the release (tpl-rendered) |
| fullnameOverride | string | `""` | Override the fully qualified release name |
| global | object | `{"defaultStorageClass":"","dnpm":{"auth":{"secretName":"{{ .Release.Name }}-dnpm-auth"},"hostname":"","tls":false},"imagePullSecrets":[],"imageRegistry":""}` | Global values shared with subcharts |
| global.defaultStorageClass | string | `""` | Global default storage class for persistent volumes. Named to match the Authup subchart's own global.defaultStorageClass so setting it here also applies to Authup's built-in PostgreSQL/MySQL/Valkey PVCs. |
| global.dnpm | object | `{"auth":{"secretName":"{{ .Release.Name }}-dnpm-auth"},"hostname":"","tls":false}` | Cross-chart DNPM:DIP settings, read by this chart's own URL derivation (backend/portal) and by the Authup wiring below. Must live under global: Helm only shares global values with subcharts, and the Authup subchart's server.publicUrl/trustedOrigins/ingress.hostname below are tpl-rendered in ITS OWN context, so they can only see this data if it arrives via global. Requires authup/helm >= 0.2.2: 0.2.0 and 0.2.1 shipped a closed (additionalProperties: false) global schema node that rejected this key outright, aborting the render the moment authup.enabled=true. |
| global.dnpm.auth.secretName | string | `"{{ .Release.Name }}-dnpm-auth"` | Name of the Secret holding the Authup admin password and system client secret. Rendered as a template on both sides: this chart creates it, the Authup subchart reads it through authup.auth.existingSecret. Overriding it here means overriding authup.auth.existingSecret too. |
| global.dnpm.hostname | string | `""` | Public hostname of the node, shared by every route ("" = no ingress) |
| global.dnpm.tls | bool | `false` | Serve the public hostname over https |
| global.imagePullSecrets | list | `[]` | Global image pull secrets |
| global.imageRegistry | string | `""` | Global image registry override |
| nameOverride | string | `""` | Override the chart name |
| namespaceOverride | string | `""` | Override the release namespace |
| portal.publicUrl | string | `""` | Browser-facing base URL of the portal. Empty derives it from global.dnpm.hostname and global.dnpm.tls (<publicBaseUrl>/). |
| serviceAccount.annotations | object | `{}` | ServiceAccount annotations |
| serviceAccount.automountServiceAccountToken | bool | `false` | Mount the API token into the pods |
| serviceAccount.create | bool | `true` | Create a ServiceAccount for the workloads |
| serviceAccount.name | string | `""` | ServiceAccount name ("" = generated from the release name) |
| site.id | string | `""` | Site identifier as registered with the DNPM broker, e.g. "UKT" |
| site.name | string | `""` | Human readable site name, e.g. "Tuebingen" |

----------------------------------------------
Autogenerated from chart metadata using [helm-docs v1.14.2](https://github.com/norwoodj/helm-docs/releases/v1.14.2)
