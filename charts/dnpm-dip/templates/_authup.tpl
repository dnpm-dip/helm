{{/*
In-cluster Authup URL. The Authup chart names its server Service
"<release>-authup-server" on port 3000 (verified by rendering it). Authup is
an unconditional subchart dependency (Chart.yaml carries no `condition:`), so
this always resolves to that Service; validations.yaml's Authup Service-name
derivation guard fails the render instead of silently composing a URL that
points at a Service that does not exist (a release name Authup's own
fullname helper would truncate or rename, or authup.fullnameOverride /
nameOverride).
*/}}
{{- define "dnpm.authup.internalUrl" -}}
{{- printf "http://%s-authup-server:3000" .Release.Name -}}
{{- end -}}

{{/*
OAuth2 client the backend authenticates as: Authup's built-in system client,
seeded whenever authup.auth.systemClientEnabled is true (the chart's default,
guarded in validations.yaml).
*/}}
{{- define "dnpm.authup.clientId" -}}
system
{{- end -}}

{{- define "dnpm.authup.clientSecretName" -}}
{{- include "dnpm.auth.secretName" . -}}
{{- end -}}

{{- define "dnpm.authup.clientSecretKey" -}}
{{- .Values.auth.secretKeys.systemClientSecretKey -}}
{{- end -}}
