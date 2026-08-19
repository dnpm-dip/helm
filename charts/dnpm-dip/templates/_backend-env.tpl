{{/*
HGNC gene-set URL: an explicit backend.hgnc.genesetUrl wins, otherwise the
in-chart broker proxy Service when brokerProxy.enabled, otherwise the
official HUGO URL. Mirrors the compose deployment's own fallback chain.
*/}}
{{- define "dnpm.backend.hgncUrl" -}}
{{- if .Values.backend.hgnc.genesetUrl -}}
{{- include "dnpm.tplvalues.render" (dict "value" .Values.backend.hgnc.genesetUrl "context" .) -}}
{{- else if .Values.brokerProxy.enabled -}}
{{- printf "http://%s:9010/hgnc_complete_set.json" (include "dnpm.brokerProxy.fullname" .) -}}
{{- else -}}
https://storage.googleapis.com/public-download-files/hgnc/json/json/hgnc_complete_set.json
{{- end -}}
{{- end -}}

{{/*
Non-secret backend environment (the env ConfigMap's data). Every strict
boolean-shaped or numeric value goes through toString | quote so an int
default (e.g. randomData.rd: -1) renders as the string env vars require.
*/}}
{{- define "dnpm.backend.configEnv" -}}
{{- /* Evaluated unconditionally (not inside the `if` below) so the URL-scheme
       assertion in dnpm.apiUrl keeps firing on every render, which is what
       architecture.md rule 10 depends on. Only the EMISSION is conditional:
       an empty HATEOAS_HOST is not the same as an unset one - the
       api-gateway would advertise "" as this node's own address to peers,
       instead of falling back to its own default. */}}
{{- $apiUrl := include "dnpm.apiUrl" . -}}
LOCAL_SITE: {{ printf "%s:%s" .Values.site.id .Values.site.name | quote }}
HTTP_PORT: "9000"
CONNECTOR_TYPE: {{ .Values.backend.connector.type | quote }}
{{- if $apiUrl }}
HATEOAS_HOST: {{ $apiUrl | quote }}
{{- end }}
RD_RANDOM_DATA: {{ .Values.backend.randomData.rd | toString | quote }}
MTB_RANDOM_DATA: {{ .Values.backend.randomData.mtb | toString | quote }}
TZ: {{ .Values.backend.timezone | quote }}
{{- if .Values.backend.federatedQueryUseCases }}
ACTIVE_FEDERATED_QUERY_USE_CASES: {{ join "," .Values.backend.federatedQueryUseCases | quote }}
{{- end }}
HGNC_GENESET_URL: {{ include "dnpm.backend.hgncUrl" . | quote }}
{{- /* Overrides the image's own baked JAVA_OPTS=-Xmx2g (a fixed heap that
       ignores backend.resources.limits.memory and OOM-kills the container
       regardless of what that limit is set to): see backend.javaOpts in
       values.yaml for the full rationale and the verification commands. */}}
JAVA_OPTS: {{ .Values.backend.javaOpts | quote }}
{{- /* Every first-class env name emitted above (plus AUTHUP_URL and
       APPLICATION_SECRET, which dnpm.backend.secretEnv below renders as
       secret-backed entries) must have a matching guidance string here. Keep
       this dict adjacent to the emissions it guards: a future env var added
       above without a matching entry here would let backend.config silently
       shadow it (a duplicate map key, last-key-wins) instead of failing the
       render, which is exactly the broker-mismatch / dead-login class of
       misconfiguration this chart fails loudly on elsewhere. */}}
{{- $reservedGuidance := dict
  "LOCAL_SITE" "set site.id and site.name instead"
  "HTTP_PORT" "the container port is fixed by the chart and is not configurable"
  "CONNECTOR_TYPE" "set backend.connector.type instead"
  "HATEOAS_HOST" "set backend.publicUrl (or global.dnpm.hostname / global.dnpm.tls) instead"
  "RD_RANDOM_DATA" "set backend.randomData.rd instead"
  "MTB_RANDOM_DATA" "set backend.randomData.mtb instead"
  "TZ" "set backend.timezone instead"
  "ACTIVE_FEDERATED_QUERY_USE_CASES" "set backend.federatedQueryUseCases instead"
  "HGNC_GENESET_URL" "set backend.hgnc.genesetUrl instead"
  "JAVA_OPTS" "set backend.javaOpts instead; the image bakes JAVA_OPTS=-Xmx2g, a fixed heap that ignores backend.resources.limits.memory and OOM-kills the container, so the chart must own this env var to size the heap from the container's actual memory limit"
  "AUTHUP_URL" "set externalAuthup.clientId / externalAuthup.internalUrl instead; this env carries the Authup credential and is always rendered as a secret-backed entry, never through backend.config"
  "APPLICATION_SECRET" "set auth.applicationSecret instead; this env is always rendered as a secret-backed entry, never through backend.config"
-}}
{{- range $k, $v := .Values.backend.config }}
{{- if hasKey $reservedGuidance $k }}
{{- fail (printf "dnpm-dip: backend.config.%s collides with the first-class %s env var; %s" $k $k (get $reservedGuidance $k)) }}
{{- end }}
{{ $k }}: {{ $v | toString | quote }}
{{- end }}
{{- end -}}

{{/*
Secret-bearing env entries, rendered as a container env list (not a map):
each needs its own valueFrom.secretKeyRef, which a ConfigMap-backed map
cannot express.

The api-gateway takes ONE AUTHUP_URL with the credential inline
(client://system:SECRET@http://host:3000). Kubernetes only expands a
$(VAR) reference in an env value when VAR is defined EARLIER in the same
container's env list, so DNPM_AUTHUP_CLIENT_SECRET must precede AUTHUP_URL
and the two must stay adjacent: reordering them silently ships the literal
string "$(DNPM_AUTHUP_CLIENT_SECRET)" as the password instead of expanding
it. This is also why the credential is never rendered into the env
ConfigMap: it only ever exists as a Secret-sourced env var, referenced by
name from AUTHUP_URL's literal value.
*/}}
{{- define "dnpm.backend.secretEnv" -}}
- name: APPLICATION_SECRET
  valueFrom:
    secretKeyRef:
      name: {{ include "dnpm.auth.secretName" . }}
      key: {{ .Values.auth.secretKeys.applicationSecretKey }}
{{- /* DNPM_AUTHUP_CLIENT_SECRET must stay immediately before AUTHUP_URL: see
       this define's doc comment above for why the order is load-bearing. */}}
- name: DNPM_AUTHUP_CLIENT_SECRET
  valueFrom:
    secretKeyRef:
      name: {{ include "dnpm.authup.clientSecretName" . }}
      key: {{ include "dnpm.authup.clientSecretKey" . }}
- name: AUTHUP_URL
  value: {{ printf "client://%s:$(DNPM_AUTHUP_CLIENT_SECRET)@%s" (include "dnpm.authup.clientId" .) (include "dnpm.authup.internalUrl" .) | quote }}
{{- end -}}

{{/*
Name of the config ConfigMap mounted at /dnpm_config: backend.existingConfigMap
wins, otherwise the chart-managed one from configmap-config.yaml. Single
source shared by that ConfigMap's own metadata.name and the volume that
mounts it here, so the two can never diverge.
*/}}
{{- define "dnpm.backend.configMapName" -}}
{{- if .Values.backend.existingConfigMap -}}
{{- include "dnpm.tplvalues.render" (dict "value" .Values.backend.existingConfigMap "context" .) -}}
{{- else -}}
{{- printf "%s-config" (include "dnpm.backend.fullname" .) -}}
{{- end -}}
{{- end -}}

{{/*
Name of the PersistentVolumeClaim backing /dnpm_data: backend.persistence.existingClaim
wins, otherwise the chart-managed one from pvc.yaml. Single source shared by
that PVC's own metadata.name and the volume that claims it here.
*/}}
{{- define "dnpm.backend.pvcName" -}}
{{- if .Values.backend.persistence.existingClaim -}}
{{- include "dnpm.tplvalues.render" (dict "value" .Values.backend.persistence.existingClaim "context" .) -}}
{{- else -}}
{{- printf "%s-data" (include "dnpm.backend.fullname" .) -}}
{{- end -}}
{{- end -}}

{{/*
Shared volumes / volumeMounts for the backend container. The config
ConfigMap (the three files the entrypoint passes unconditionally, see
configmap-config.yaml) mounts read-only at /dnpm_config; the data volume
(the PVC, or an emptyDir when persistence is off, accepting data loss on
every restart) mounts read-write at /dnpm_data.
*/}}
{{- define "dnpm.backend.volumeMounts" -}}
- name: config
  mountPath: /dnpm_config
  readOnly: true
- name: data
  mountPath: /dnpm_data
{{- end -}}

{{- define "dnpm.backend.volumes" -}}
- name: config
  configMap:
    name: {{ include "dnpm.backend.configMapName" . }}
- name: data
  {{- if .Values.backend.persistence.enabled }}
  persistentVolumeClaim:
    claimName: {{ include "dnpm.backend.pvcName" . }}
  {{- else }}
  emptyDir: {}
  {{- end }}
{{- end -}}
