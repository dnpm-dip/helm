{{/*
Browser-facing portal API URL: portal.apiUrl wins, otherwise the derived
public API URL (dnpm.apiUrl). This is what the user's BROWSER fetches, so it
must stay publicly reachable, never a cluster-internal name.
*/}}
{{- define "dnpm.portal.apiUrl" -}}
{{- if .Values.portal.apiUrl -}}
{{- include "dnpm.assertUrlScheme" (dict "value" (include "dnpm.tplvalues.render" (dict "value" .Values.portal.apiUrl "context" .)) "name" "portal.apiUrl") -}}
{{- else -}}
{{- include "dnpm.apiUrl" . -}}
{{- end -}}
{{- end -}}

{{/*
Server-side (SSR) API URL: portal.internalApiUrl wins, otherwise the
in-cluster backend Service, so SSR traffic never leaves the cluster.
*/}}
{{- define "dnpm.portal.internalApiUrl" -}}
{{- if .Values.portal.internalApiUrl -}}
{{- include "dnpm.assertUrlScheme" (dict "value" (include "dnpm.tplvalues.render" (dict "value" .Values.portal.internalApiUrl "context" .)) "name" "portal.internalApiUrl") -}}
{{- else -}}
{{- printf "http://%s:%v" (include "dnpm.backend.fullname" .) .Values.backend.service.ports.http -}}
{{- end -}}
{{- end -}}

{{/*
Browser-facing Authup URL: portal.authupUrl wins, otherwise the derived
Authup public URL (dnpm.authup.publicUrl).
*/}}
{{- define "dnpm.portal.authupUrl" -}}
{{- if .Values.portal.authupUrl -}}
{{- include "dnpm.assertUrlScheme" (dict "value" (include "dnpm.tplvalues.render" (dict "value" .Values.portal.authupUrl "context" .)) "name" "portal.authupUrl") -}}
{{- else -}}
{{- include "dnpm.authup.publicUrl" . -}}
{{- end -}}
{{- end -}}

{{/*
Server-side (SSR) Authup URL: portal.internalAuthupUrl wins, otherwise the
same in-cluster Authup URL the backend already authenticates against
(dnpm.authup.internalUrl, see _authup.tpl), so both components agree on one
Authup endpoint unless an operator explicitly overrides the portal's alone.
*/}}
{{- define "dnpm.portal.internalAuthupUrl" -}}
{{- if .Values.portal.internalAuthupUrl -}}
{{- include "dnpm.assertUrlScheme" (dict "value" (include "dnpm.tplvalues.render" (dict "value" .Values.portal.internalAuthupUrl "context" .)) "name" "portal.internalAuthupUrl") -}}
{{- else -}}
{{- include "dnpm.authup.internalUrl" . -}}
{{- end -}}
{{- end -}}

{{/*
Non-secret portal environment (the env ConfigMap's data). This is the point
of the SSR/browser URL split: NUXT_PUBLIC_* values are fetched by the user's
BROWSER and must be publicly reachable; NUXT_API_URL and NUXT_AUTHUP_URL are
read server-side only (SSR) and default to in-cluster Service URLs so that
traffic never leaves the cluster. Mixing the two up produces a UI that works
for the operator (same machine as the cluster) and fails for every real
user. NUXT_PUBLIC_COOKIE_DOMAIN is deliberately never set here: sharing a
cookie domain between the portal and the hosted auth pages is unsupported.
*/}}
{{- define "dnpm.portal.configEnv" -}}
{{- /* The two NUXT_PUBLIC_* URLs are OMITTED when nothing derives them (no
       global.dnpm.hostname and no explicit override), never emitted empty:
       an empty value would render as the bare "/" below, which the browser
       resolves against the PORTAL's own origin, so every API and login call
       would silently hit the portal instead of failing visibly. The SSR pair
       always resolves (in-cluster Service URLs), so they are unconditional. */}}
{{- $publicApiUrl := include "dnpm.portal.apiUrl" . -}}
{{- $publicAuthupUrl := include "dnpm.portal.authupUrl" . -}}
NUXT_API_URL: {{ printf "%s/" (include "dnpm.portal.internalApiUrl" . | trimSuffix "/") | quote }}
{{- if $publicApiUrl }}
NUXT_PUBLIC_API_URL: {{ printf "%s/" ($publicApiUrl | trimSuffix "/") | quote }}
{{- end }}
NUXT_AUTHUP_URL: {{ printf "%s/" (include "dnpm.portal.internalAuthupUrl" . | trimSuffix "/") | quote }}
{{- if $publicAuthupUrl }}
NUXT_PUBLIC_AUTHUP_URL: {{ printf "%s/" ($publicAuthupUrl | trimSuffix "/") | quote }}
{{- end }}
NUXT_PUBLIC_AUTHUP_CLIENT_ID: {{ .Values.portal.authupClientId | quote }}
NUXT_PUBLIC_AUTHUP_REALM_ID: {{ .Values.portal.authupRealmId | quote }}
{{- /* Every first-class env name emitted above must have a matching
       guidance string here, mirroring dnpm.backend.configEnv's collision
       guard in _backend-env.tpl: a future NUXT_* var added above without a
       matching entry here would let portal.config silently shadow it (a
       duplicate map key, last-key-wins) instead of failing the render,
       which is exactly the dead-login class of misconfiguration this chart
       fails loudly on elsewhere. */}}
{{- $reservedGuidance := dict
  "NUXT_PUBLIC_API_URL" "set portal.apiUrl instead"
  "NUXT_API_URL" "set portal.internalApiUrl instead"
  "NUXT_PUBLIC_AUTHUP_URL" "set portal.authupUrl instead"
  "NUXT_AUTHUP_URL" "set portal.internalAuthupUrl instead"
  "NUXT_PUBLIC_AUTHUP_CLIENT_ID" "set portal.authupClientId instead"
  "NUXT_PUBLIC_AUTHUP_REALM_ID" "set portal.authupRealmId instead"
-}}
{{- range $k, $v := .Values.portal.config }}
{{- if hasKey $reservedGuidance $k }}
{{- fail (printf "dnpm-dip: portal.config.%s collides with the first-class %s env var; %s" $k $k (get $reservedGuidance $k)) }}
{{- end }}
{{ $k }}: {{ $v | toString | quote }}
{{- end }}
{{- end -}}
