{{/*
Name of the certificate Secret: brokerProxy.tls.existingSecret wins, otherwise
the chart-managed one from broker-proxy/secret.yaml. Single source shared by
that Secret's own metadata.name and the volume that mounts it below, so the
two can never diverge.
*/}}
{{- define "dnpm.brokerProxy.secretName" -}}
{{- if .Values.brokerProxy.tls.existingSecret -}}
{{- include "dnpm.tplvalues.render" (dict "value" .Values.brokerProxy.tls.existingSecret "context" .) -}}
{{- else -}}
{{- printf "%s-tls" (include "dnpm.brokerProxy.fullname" .) -}}
{{- end -}}
{{- end -}}

{{/*
Whether the chart-managed certificate Secret renders: only when no
existingSecret is set and at least one inline PEM value is provided. A
broker-connected node with neither is caught by validations.yaml before it
matters; a node that is not on the broker (brokerProxy.enabled=false) never
reaches this template at all.
*/}}
{{- define "dnpm.brokerProxy.renderSecret" -}}
{{- if not .Values.brokerProxy.tls.existingSecret -}}
{{- if or .Values.brokerProxy.tls.clientCert .Values.brokerProxy.tls.clientKey .Values.brokerProxy.tls.caChain -}}
true
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
Name of the nginx config ConfigMap.
*/}}
{{- define "dnpm.brokerProxy.configMapName" -}}
{{- printf "%s-config" (include "dnpm.brokerProxy.fullname" .) -}}
{{- end -}}

{{/*
Shared volumes / volumeMounts for the broker proxy container. The rendered
nginx config mounts at /etc/nginx/conf.d/default.conf via subPath, so it
replaces only that one file and leaves the rest of the image's /etc/nginx/conf.d
alone. The certificate Secret mounts read-only at /etc/nginx/certs (tls.crt,
tls.key, ca-chain.pem: the exact paths the ConfigMap's proxy_ssl_* directives
reference).
*/}}
{{- define "dnpm.brokerProxy.volumeMounts" -}}
- name: config
  mountPath: /etc/nginx/conf.d/default.conf
  subPath: default.conf
  readOnly: true
- name: certs
  mountPath: /etc/nginx/certs
  readOnly: true
{{- end -}}

{{- define "dnpm.brokerProxy.volumes" -}}
- name: config
  configMap:
    name: {{ include "dnpm.brokerProxy.configMapName" . }}
- name: certs
  secret:
    secretName: {{ include "dnpm.brokerProxy.secretName" . }}
{{- end -}}
