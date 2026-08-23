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
Whether ANY valid client-certificate material is configured for the broker
proxy: either brokerProxy.tls.existingSecret, or all three inline PEM values
(which is what makes dnpm.brokerProxy.renderSecret render the chart-managed
Secret). Drives three things together: whether the certs Secret volume is
mounted, whether broker-proxy/configmap.yaml emits the proxy_ssl_certificate/
proxy_ssl_certificate_key/proxy_ssl_trusted_certificate directives that
reference it, and the checksum/secret annotation on the Deployment.

False for the legitimate "nothing configured" degraded state (validations.yaml
allows brokerProxy.enabled with no certificate material at all: the proxy
still deploys and starts, it just cannot authenticate to the broker - see the
comment there). A PARTIAL configuration never reaches this helper's "false"
branch at all: dnpm.brokerProxy.renderSecret itself fails the render before
any template that calls this helper finishes evaluating.
*/}}
{{- define "dnpm.brokerProxy.tlsConfigured" -}}
{{- if .Values.brokerProxy.tls.existingSecret -}}
true
{{- else if include "dnpm.brokerProxy.renderSecret" . -}}
true
{{- end -}}
{{- end -}}

{{/*
Shared volumes / volumeMounts for the broker proxy container. The rendered
nginx config mounts at /etc/nginx/conf.d/default.conf via subPath, so it
replaces only that one file and leaves the rest of the image's /etc/nginx/conf.d
alone. The certificate Secret mounts read-only at /etc/nginx/certs (tls.crt,
tls.key, ca-chain.pem: the exact paths the ConfigMap's proxy_ssl_* directives
reference) ONLY when dnpm.brokerProxy.tlsConfigured - mounting a Secret that
no template creates would leave the pod stuck in ContainerCreating instead of
the degraded-but-running state the "no certificate" case is meant to reach.
*/}}
{{- define "dnpm.brokerProxy.volumeMounts" -}}
- name: config
  mountPath: /etc/nginx/conf.d/default.conf
  subPath: default.conf
  readOnly: true
{{- if include "dnpm.brokerProxy.tlsConfigured" . }}
- name: certs
  mountPath: /etc/nginx/certs
  readOnly: true
{{- end }}
{{- end -}}

{{- define "dnpm.brokerProxy.volumes" -}}
- name: config
  configMap:
    name: {{ include "dnpm.brokerProxy.configMapName" . }}
{{- if include "dnpm.brokerProxy.tlsConfigured" . }}
- name: certs
  secret:
    secretName: {{ include "dnpm.brokerProxy.secretName" . }}
{{- end }}
{{- end -}}
