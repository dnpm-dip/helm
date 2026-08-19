{{/*
Resolve a secret value with upgrade stability, returned RAW (not base64).
Order: explicit value -> existing Secret content (lookup) -> generated random.
lookup is inert under `helm template` / ArgoCD-style renders; in that case a
fresh random is produced per render. GitOps users should set explicit values or
use existingSecret references.
Usage: {{ include "dnpm.secret.rawValue" (dict "secretName" "name" "key" "k" "value" .Values.<key> "length" 32 "context" $) }}
*/}}
{{- define "dnpm.secret.rawValue" -}}
{{- if .value -}}
{{- .value -}}
{{- else -}}
{{- $existing := lookup "v1" "Secret" (include "dnpm.namespace" .context) .secretName -}}
{{- if and $existing $existing.data (hasKey $existing.data .key) -}}
{{- index $existing.data .key | b64dec -}}
{{- else -}}
{{- randAlphaNum (.length | default 32 | int) -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
Name of the shared auth Secret. Both this chart and the Authup subchart resolve
it from global.dnpm.auth.secretName, so neither has to guess a name the other
generated.
*/}}
{{- define "dnpm.auth.secretName" -}}
{{- if .Values.auth.existingSecret -}}
{{- include "dnpm.tplvalues.render" (dict "value" .Values.auth.existingSecret "context" .) -}}
{{- else -}}
{{- include "dnpm.tplvalues.render" (dict "value" .Values.global.dnpm.auth.secretName "context" .) -}}
{{- end -}}
{{- end -}}
