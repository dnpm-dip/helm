{{/*
Shared Ingress renderer. Ported from authup/helm's authup.ingress: same
shape (path/pathType/annotations/tls/certManager/extraHosts/extraPaths/
extraTls/extraRules), renamed to the dnpm prefix, plus an explicit
servicePort so callers are never coupled to a fixed "http" port name.
Usage: {{ include "dnpm.ingress" (dict "context" $ "component" "backend" "name" (include "dnpm.backend.fullname" $) "ingress" .Values.backend.ingress "serviceName" ... "servicePort" ...) }}
*/}}
{{- define "dnpm.ingress" -}}
{{- $ctx := .context -}}
{{- $ing := .ingress -}}
{{- $hostname := "" -}}
{{- if $ing.hostname -}}
{{- $hostname = include "dnpm.tplvalues.render" (dict "value" $ing.hostname "context" $ctx) -}}
{{- end -}}
{{- /* An unset (null) tls follows global.dnpm.tls, the same value every
       derived URL uses: an https:// public URL served by a route with no tls
       block is a broken node, and making the operator repeat the same
       boolean per route is how that happened. An explicit true/false pins
       it, which is what a setup terminating TLS in front of the ingress
       controller needs. */}}
{{- $tls := $ing.tls -}}
{{- if kindIs "invalid" $tls -}}
{{- $tls = $ctx.Values.global.dnpm.tls -}}
{{- end -}}
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: {{ .name }}
  namespace: {{ include "dnpm.namespace" $ctx | quote }}
  labels: {{- include "dnpm.labels" (dict "context" $ctx "component" .component) | nindent 4 }}
  annotations:
    {{- include "dnpm.annotations" (dict "context" $ctx) | nindent 4 }}
    {{- if $ing.certManager }}
    kubernetes.io/tls-acme: "true"
    {{- end }}
    {{- if $ing.annotations }}
    {{- include "dnpm.tplvalues.render" (dict "value" $ing.annotations "context" $ctx) | nindent 4 }}
    {{- end }}
spec:
  {{- if $ing.ingressClassName }}
  ingressClassName: {{ $ing.ingressClassName | quote }}
  {{- end }}
  rules:
    {{- if $hostname }}
    - host: {{ $hostname | quote }}
      http:
        paths:
          - path: {{ $ing.path }}
            pathType: {{ $ing.pathType }}
            backend:
              service:
                name: {{ .serviceName }}
                port:
                  number: {{ .servicePort }}
          {{- if $ing.extraPaths }}
          {{- include "dnpm.tplvalues.render" (dict "value" $ing.extraPaths "context" $ctx) | nindent 10 }}
          {{- end }}
    {{- end }}
    {{- range $ing.extraHosts }}
    - host: {{ include "dnpm.tplvalues.render" (dict "value" .name "context" $ctx) | quote }}
      http:
        paths:
          - path: {{ .path | default "/" }}
            pathType: {{ .pathType | default "Prefix" }}
            backend:
              service:
                name: {{ $.serviceName }}
                port:
                  number: {{ $.servicePort }}
    {{- end }}
    {{- if $ing.extraRules }}
    {{- include "dnpm.tplvalues.render" (dict "value" $ing.extraRules "context" $ctx) | nindent 4 }}
    {{- end }}
  {{- if or (and $hostname (or $tls $ing.certManager)) $ing.extraTls }}
  tls:
    {{- if and $hostname (or $tls $ing.certManager) }}
    - hosts:
        - {{ $hostname | quote }}
      {{- /* Derived from the component name, not the hostname: a wildcard host
             would produce an invalid Secret name, and a shared hostname across
             multiple routes (e.g. the backend's /api route and its peer2peer/etl
             guards) would make several ingresses fight over one secret. */}}
      secretName: {{ printf "%s-tls" .name | quote }}
    {{- end }}
    {{- if $ing.extraTls }}
    {{- include "dnpm.tplvalues.render" (dict "value" $ing.extraTls "context" $ctx) | nindent 4 }}
    {{- end }}
  {{- end }}
{{- end -}}

{{/*
Shared Gateway API HTTPRoute renderer. Ported from authup/helm's
authup.httproute: the rule's matches and filters are VALUES
(<component>.route.matches / .filters), not derived here. That is what makes
the Gateway API path express the same /api strip the Ingress path does - the
backend's defaults carry a PathPrefix /api match plus a ReplacePrefixMatch /
rewrite, because an empty matches list is the Gateway API's PathPrefix "/"
catch-all and would have the backend and the portal both claim every request
on the shared hostname. validations.yaml guards the case where an operator
empties matches while the public URL still carries a path.
Usage: {{ include "dnpm.httproute" (dict "context" $ "component" "backend" "name" ... "route" .Values.backend.route "serviceName" ... "servicePort" ... "publicUrl" (include "dnpm.apiUrl" $)) }}
*/}}
{{- define "dnpm.httproute" -}}
{{- $ctx := .context -}}
{{- $route := .route -}}
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: {{ .name }}
  namespace: {{ include "dnpm.namespace" $ctx | quote }}
  labels: {{- include "dnpm.labels" (dict "context" $ctx "component" .component) | nindent 4 }}
  annotations:
    {{- include "dnpm.annotations" (dict "context" $ctx) | nindent 4 }}
    {{- if $route.annotations }}
    {{- include "dnpm.tplvalues.render" (dict "value" $route.annotations "context" $ctx) | nindent 4 }}
    {{- end }}
spec:
  {{- if $route.parentRefs }}
  parentRefs: {{- include "dnpm.tplvalues.render" (dict "value" $route.parentRefs "context" $ctx) | nindent 4 }}
  {{- end }}
  {{- $hostnames := $route.hostnames -}}
  {{- if not $hostnames }}
  {{- $derived := include "dnpm.urlOrigin" (dict "value" .publicUrl) -}}
  {{- if $derived }}
  {{- /* Gateway API hostnames must not carry a port. */}}
  {{- $hostnames = list (regexReplaceAll ":[0-9]+$" (regexReplaceAll "^https?://" $derived "") "") -}}
  {{- end }}
  {{- end }}
  {{- if $hostnames }}
  hostnames:
    {{- range $hostnames }}
    - {{ include "dnpm.tplvalues.render" (dict "value" . "context" $ctx) | quote }}
    {{- end }}
  {{- end }}
  rules:
    - backendRefs:
        - name: {{ .serviceName }}
          port: {{ .servicePort }}
      {{- if $route.matches }}
      matches: {{- include "dnpm.tplvalues.render" (dict "value" $route.matches "context" $ctx) | nindent 8 }}
      {{- end }}
      {{- if $route.filters }}
      filters: {{- include "dnpm.tplvalues.render" (dict "value" $route.filters "context" $ctx) | nindent 8 }}
      {{- end }}
{{- end -}}
