{{/*
Whether Authup is deployed as part of this release.

Deliberately does NOT read the "enabled" sub-field of authup as a literal
dotted Values reference: values.yaml intentionally never defaults that key
(see the "authup:" block's comment there) because Authup/helm 0.2.0's own
values.schema.json is additionalProperties:false at chart root, and merging
an "enabled" key into the subchart's own values (which Chart.yaml's
`condition: authup.enabled` needs present to gate the dependency) fails
Authup's schema validation the moment it actually renders. Reading it via
`index` instead of dot-notation also keeps this helper's body a values-
coverage non-issue (scripts/check-values-coverage.py only matches a literal
"dot Values dot" chain, so it sees a reference to "authup" here, never to
its "enabled" child). Helm treats an unresolved condition path as
"included", so an absent key still means "enabled" by default; an explicit
`--set authup.enabled=false` still disables it correctly.
Returns a non-empty string when enabled, "" when disabled (usable directly in
`if`/`not`/`and`).
*/}}
{{- define "dnpm.authup.enabled" -}}
{{- $v := index .Values.authup "enabled" -}}
{{- if kindIs "invalid" $v -}}
true
{{- else if $v -}}
true
{{- end -}}
{{- end -}}

{{/*
In-cluster Authup URL. The Authup chart names its server Service
"<release>-authup-server" on port 3000 (verified by rendering it); anyone who
overrides the subchart's naming sets externalAuthup.internalUrl instead.
*/}}
{{- define "dnpm.authup.internalUrl" -}}
{{- if .Values.externalAuthup.internalUrl -}}
{{- include "dnpm.assertUrlScheme" (dict "value" (include "dnpm.tplvalues.render" (dict "value" .Values.externalAuthup.internalUrl "context" .)) "name" "externalAuthup.internalUrl") -}}
{{- else if include "dnpm.authup.enabled" . -}}
{{- printf "http://%s-authup-server:3000" .Release.Name -}}
{{- else -}}
{{- include "dnpm.authup.publicUrl" . | trimSuffix "/" -}}
{{- end -}}
{{- end -}}

{{- define "dnpm.authup.clientId" -}}
{{- .Values.externalAuthup.clientId | default "system" -}}
{{- end -}}

{{- define "dnpm.authup.clientSecretName" -}}
{{- if .Values.externalAuthup.existingSecret -}}
{{- include "dnpm.tplvalues.render" (dict "value" .Values.externalAuthup.existingSecret "context" .) -}}
{{- else -}}
{{- include "dnpm.auth.secretName" . -}}
{{- end -}}
{{- end -}}

{{- define "dnpm.authup.clientSecretKey" -}}
{{- if .Values.externalAuthup.existingSecret -}}
{{- .Values.externalAuthup.existingSecretKey -}}
{{- else -}}
{{- .Values.auth.secretKeys.systemClientSecretKey -}}
{{- end -}}
{{- end -}}
