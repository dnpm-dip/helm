{{/*
Authup's own fullname, reproduced in this chart's context. A faithful port of
"authup.fullname" (charts/authup-<version>.tgz, templates/_helpers.tpl): a
fullnameOverride wins outright, otherwise the release name gets an "-authup"
segment unless it already contains the chart name, and the result truncates
at 63.

Reproduced rather than guarded against. An earlier revision hardcoded
"<release>-authup-server" and made validations.yaml REFUSE the four
configurations that hardcoding got wrong (a release name over 45 characters,
one already containing "authup", authup.nameOverride, authup.fullnameOverride),
telling the operator to rename their release. Every input the subchart's own
helper reads is in scope here, so deriving is strictly better than refusing.

The subchart's name/fullname overrides are read through `index` because this
chart's values.yaml deliberately does not declare them (see the authup: block
there), which a literal dotted chain naming them would turn into a
values-coverage false positive. "authup" is Chart.yaml's dependency name, and
therefore both the subchart's own .Chart.Name and the values key its block
lives under.
*/}}
{{- define "dnpm.authup.fullname" -}}
{{- $authup := .Values.authup | default dict -}}
{{- if index $authup "fullnameOverride" -}}
{{- index $authup "fullnameOverride" | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- $name := default "authup" (index $authup "nameOverride") -}}
{{- if contains $name .Release.Name -}}
{{- .Release.Name | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
Name of Authup's server Service. Authup truncates its fullname at 52 BEFORE
appending the component suffix, so a long release name cannot swallow the
"-server" segment.
*/}}
{{- define "dnpm.authup.server.fullname" -}}
{{- printf "%s-server" (include "dnpm.authup.fullname" . | trunc 52 | trimSuffix "-") -}}
{{- end -}}

{{/*
In-cluster Authup URL. Both halves are derived, not assumed: the Service name
from Authup's own naming rules above, the port from the subchart's
server.service.ports.http (3000 is Authup's default, and Helm coalesces the
subchart's defaults into .Values.authup here, so `dig` only falls back to the
literal when the key is gone entirely). Read through `dig` for the same
values-coverage reason as the overrides above. Authup is an unconditional
subchart dependency (Chart.yaml carries no `condition:`), so this Service
always exists.
*/}}
{{- define "dnpm.authup.internalUrl" -}}
{{- $port := dig "server" "service" "ports" "http" 3000 (.Values.authup | default dict) -}}
{{- printf "http://%s:%v" (include "dnpm.authup.server.fullname" .) $port -}}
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
