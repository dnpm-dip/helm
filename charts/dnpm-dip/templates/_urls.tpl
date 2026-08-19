{{/*
Public scheme for every browser-facing URL.
*/}}
{{- define "dnpm.publicScheme" -}}
{{- ternary "https" "http" .Values.global.dnpm.tls -}}
{{- end -}}

{{/*
Public base URL: scheme + hostname, no trailing slash. "" when no hostname is set.
*/}}
{{- define "dnpm.publicBaseUrl" -}}
{{- $host := include "dnpm.tplvalues.render" (dict "value" .Values.global.dnpm.hostname "context" .) -}}
{{- if $host -}}
{{- printf "%s://%s" (include "dnpm.publicScheme" .) $host -}}
{{- end -}}
{{- end -}}

{{/*
Browser-facing API base URL (HATEOAS_HOST). The /api prefix exists only
externally: the api-gateway serves at root and the route strips the prefix.
*/}}
{{- define "dnpm.apiUrl" -}}
{{- $base := include "dnpm.publicBaseUrl" . -}}
{{- if .Values.backend.publicUrl -}}
{{- include "dnpm.assertUrlScheme" (dict "value" (include "dnpm.tplvalues.render" (dict "value" .Values.backend.publicUrl "context" .)) "name" "backend.publicUrl") -}}
{{- else if $base -}}
{{- printf "%s/api" $base -}}
{{- end -}}
{{- end -}}

{{/*
Browser-facing portal URL. Its override lives under global.dnpm, not under
portal: Authup's trusted origins are pre-wired in values.yaml and rendered in
the SUBCHART's own context, which sees global values and nothing else, so a
portal origin kept outside global could never reach TRUSTED_ORIGINS - and an
untrusted portal origin is a login that dead-ends after the OAuth redirect,
with no render error anywhere. validations.yaml fails the render on the old
portal.publicUrl key.
*/}}
{{- define "dnpm.portalUrl" -}}
{{- $base := include "dnpm.publicBaseUrl" . -}}
{{- if .Values.global.dnpm.portalPublicUrl -}}
{{- include "dnpm.assertUrlScheme" (dict "value" (include "dnpm.tplvalues.render" (dict "value" .Values.global.dnpm.portalPublicUrl "context" .)) "name" "global.dnpm.portalPublicUrl") -}}
{{- else if $base -}}
{{- printf "%s/" $base -}}
{{- end -}}
{{- end -}}

{{/*
Browser-facing Authup URL. Always derived from global.dnpm.* (there is no
override: Authup is an unconditional subchart dependency and its publicUrl
is pre-wired from the same source in values.yaml's authup.server.publicUrl,
so the two cannot diverge). Mirrors what values.yaml pre-wires into the
subchart.
*/}}
{{- define "dnpm.authup.publicUrl" -}}
{{- $base := include "dnpm.publicBaseUrl" . -}}
{{- if $base -}}
{{- printf "%s/auth/" $base -}}
{{- end -}}
{{- end -}}

{{/*
Assert a URL carries a scheme. Runs AFTER tpl rendering, because a
template-valued URL only materializes there.
*/}}
{{- define "dnpm.assertUrlScheme" -}}
{{- $value := .value -}}
{{- if and $value (not (regexMatch "^https?://" $value)) -}}
{{- fail (printf "dnpm-dip: %s must start with http:// or https:// (got %q)" .name $value) -}}
{{- end -}}
{{- $value -}}
{{- end -}}

{{/*
Origin (scheme://host) of a URL, or "" when either part is missing.
*/}}
{{- define "dnpm.urlOrigin" -}}
{{- $u := urlParse (.value | default "") -}}
{{- if and (get $u "scheme") (get $u "host") -}}
{{- printf "%s://%s" (get $u "scheme") (get $u "host") -}}
{{- end -}}
{{- end -}}
