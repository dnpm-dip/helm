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
LOCAL_SITE: {{ printf "%s:%s" .Values.site.id .Values.site.name | quote }}
HTTP_PORT: "9000"
CONNECTOR_TYPE: {{ .Values.backend.connector.type | quote }}
HATEOAS_HOST: {{ include "dnpm.apiUrl" . | quote }}
RD_RANDOM_DATA: {{ .Values.backend.randomData.rd | toString | quote }}
MTB_RANDOM_DATA: {{ .Values.backend.randomData.mtb | toString | quote }}
TZ: {{ .Values.backend.timezone | quote }}
{{- if .Values.backend.federatedQueryUseCases }}
ACTIVE_FEDERATED_QUERY_USE_CASES: {{ join "," .Values.backend.federatedQueryUseCases | quote }}
{{- end }}
HGNC_GENESET_URL: {{ include "dnpm.backend.hgncUrl" . | quote }}
{{- range $k, $v := .Values.backend.config }}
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
