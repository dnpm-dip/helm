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
existingSecret is set and ALL THREE inline PEM values are provided. All three
together, because the nginx config references all three paths
(proxy_ssl_certificate, proxy_ssl_certificate_key,
proxy_ssl_trusted_certificate) and a partially filled Secret renders empty
tls.crt/tls.key/ca-chain.pem keys that nginx rejects at startup - a crash loop
whose cause is a values file, not the cluster. A node with none of them is
caught by validations.yaml; a node that is not on the broker
(brokerProxy.enabled=false) never reaches this template at all.
*/}}
{{- define "dnpm.brokerProxy.renderSecret" -}}
{{- if not .Values.brokerProxy.tls.existingSecret -}}
{{- $keys := dict "clientCert" .Values.brokerProxy.tls.clientCert "clientKey" .Values.brokerProxy.tls.clientKey "caChain" .Values.brokerProxy.tls.caChain -}}
{{- $missing := list -}}
{{- range $name := (keys $keys | sortAlpha) -}}
{{- if not (get $keys $name) -}}
{{- $missing = append $missing (printf "brokerProxy.tls.%s" $name) -}}
{{- end -}}
{{- end -}}
{{- if lt (len $missing) 3 -}}
{{- if $missing -}}
{{- fail (printf "dnpm-dip: the broker proxy certificate needs brokerProxy.tls.clientCert, clientKey and caChain together; missing: %s. Use brokerProxy.tls.existingSecret to supply them from a Secret you manage." (join ", " $missing)) -}}
{{- end -}}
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
