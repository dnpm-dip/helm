{{/*
Expand the name of the chart.
*/}}
{{- define "dnpm.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{/*
Release-scoped fully qualified name. Every resource name derives from this.
*/}}
{{- define "dnpm.fullname" -}}
{{- if .Values.fullnameOverride -}}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- $name := default .Chart.Name .Values.nameOverride -}}
{{- if contains $name .Release.Name -}}
{{- .Release.Name | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
Component fullnames truncate the base BEFORE suffixing, so a long release
name cannot collapse every resource onto one identical name.
*/}}
{{- define "dnpm.backend.fullname" -}}
{{- printf "%s-backend" (include "dnpm.fullname" . | trunc 52 | trimSuffix "-") -}}
{{- end -}}

{{- define "dnpm.portal.fullname" -}}
{{- printf "%s-portal" (include "dnpm.fullname" . | trunc 52 | trimSuffix "-") -}}
{{- end -}}

{{- define "dnpm.brokerProxy.fullname" -}}
{{- printf "%s-broker-proxy" (include "dnpm.fullname" . | trunc 46 | trimSuffix "-") -}}
{{- end -}}

{{- define "dnpm.polling.fullname" -}}
{{- printf "%s-polling" (include "dnpm.fullname" . | trunc 52 | trimSuffix "-") -}}
{{- end -}}

{{/*
Namespace, honoring namespaceOverride.
*/}}
{{- define "dnpm.namespace" -}}
{{- default .Release.Namespace .Values.namespaceOverride -}}
{{- end -}}

{{/*
Chart name and version label value.
*/}}
{{- define "dnpm.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{/*
Render a value that may contain templates.
Usage: {{ include "dnpm.tplvalues.render" (dict "value" .Values.<path> "context" $) }}
*/}}
{{- define "dnpm.tplvalues.render" -}}
{{- $value := typeIs "string" .value | ternary .value (toYaml .value) -}}
{{- if contains "{{" (toString $value) -}}
{{- tpl $value .context -}}
{{- else -}}
{{- $value -}}
{{- end -}}
{{- end -}}

{{/*
Standard labels.
Usage: {{ include "dnpm.labels" (dict "context" $ "component" "backend") }}
*/}}
{{- define "dnpm.labels" -}}
app.kubernetes.io/name: {{ include "dnpm.name" .context }}
app.kubernetes.io/instance: {{ .context.Release.Name }}
app.kubernetes.io/managed-by: {{ .context.Release.Service }}
helm.sh/chart: {{ include "dnpm.chart" .context }}
{{- if .context.Chart.AppVersion }}
app.kubernetes.io/version: {{ .context.Chart.AppVersion | quote }}
{{- end }}
{{- if .component }}
app.kubernetes.io/component: {{ .component }}
{{- end }}
{{- if .context.Values.commonLabels }}
{{ include "dnpm.tplvalues.render" (dict "value" .context.Values.commonLabels "context" .context) }}
{{- end }}
{{- end -}}

{{/*
Selector labels. Immutable: name + instance (+ component) only, user labels
never reach selectors.
Usage: {{ include "dnpm.matchLabels" (dict "context" $ "component" "backend") }}
*/}}
{{- define "dnpm.matchLabels" -}}
app.kubernetes.io/name: {{ include "dnpm.name" .context }}
app.kubernetes.io/instance: {{ .context.Release.Name }}
{{- if .component }}
app.kubernetes.io/component: {{ .component }}
{{- end }}
{{- end -}}

{{/*
Common annotations applied to every object.
*/}}
{{- define "dnpm.annotations" -}}
{{- if .context.Values.commonAnnotations -}}
{{ include "dnpm.tplvalues.render" (dict "value" .context.Values.commonAnnotations "context" .context) }}
{{- end -}}
{{- end -}}

{{/*
Full image reference from an image root, honoring global.imageRegistry and digest.
Usage: {{ include "dnpm.images.image" (dict "imageRoot" .Values.<component>.image "global" .Values.global "chart" .Chart) }}
*/}}
{{- define "dnpm.images.image" -}}
{{- $registry := .imageRoot.registry -}}
{{- if and .global .global.imageRegistry -}}
{{- $registry = .global.imageRegistry -}}
{{- end -}}
{{- $repository := .imageRoot.repository -}}
{{- $ref := $repository -}}
{{- if $registry -}}
{{- $ref = printf "%s/%s" $registry $repository -}}
{{- end -}}
{{- if .imageRoot.digest -}}
{{- printf "%s@%s" $ref .imageRoot.digest -}}
{{- else -}}
{{- $tag := .imageRoot.tag | default .chart.AppVersion -}}
{{- printf "%s:%s" $ref $tag -}}
{{- end -}}
{{- end -}}

{{/*
imagePullSecrets block merging global.imagePullSecrets with the pullSecrets of
one or more image roots. Every workload has its own image, so the caller
passes the list of image roots it actually renders.
Usage: {{ include "dnpm.images.pullSecrets" (dict "images" (list .Values.<component>.image) "global" .Values.global "context" $) }}
*/}}
{{- define "dnpm.images.pullSecrets" -}}
{{- $secrets := list -}}
{{- range ((.global).imagePullSecrets) -}}
{{- if kindIs "map" . -}}
{{- $secrets = append $secrets .name -}}
{{- else -}}
{{- $secrets = append $secrets . -}}
{{- end -}}
{{- end -}}
{{- range .images -}}
{{- range .pullSecrets -}}
{{- if kindIs "map" . -}}
{{- $secrets = append $secrets .name -}}
{{- else -}}
{{- $secrets = append $secrets . -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- $secrets = $secrets | uniq -}}
{{- if $secrets }}
imagePullSecrets:
{{- range $secrets }}
  - name: {{ include "dnpm.tplvalues.render" (dict "value" . "context" $.context) }}
{{- end }}
{{- end }}
{{- end -}}

{{/*
ServiceAccount name.
*/}}
{{- define "dnpm.serviceAccountName" -}}
{{- if .Values.serviceAccount.create -}}
{{- default (include "dnpm.fullname" .) .Values.serviceAccount.name -}}
{{- else -}}
{{- default "default" .Values.serviceAccount.name -}}
{{- end -}}
{{- end -}}

{{/*
Pod anti-affinity preset.
Usage: {{ include "dnpm.affinity" (dict "context" $ "component" "backend" "preset" .Values.<component>.podAntiAffinityPreset) }}
*/}}
{{- define "dnpm.affinity" -}}
{{- if eq .preset "hard" }}
podAntiAffinity:
  requiredDuringSchedulingIgnoredDuringExecution:
    - topologyKey: kubernetes.io/hostname
      labelSelector:
        matchLabels: {{- include "dnpm.matchLabels" (dict "context" .context "component" .component) | nindent 10 }}
{{- else if eq .preset "soft" }}
podAntiAffinity:
  preferredDuringSchedulingIgnoredDuringExecution:
    - weight: 1
      podAffinityTerm:
        topologyKey: kubernetes.io/hostname
        labelSelector:
          matchLabels: {{- include "dnpm.matchLabels" (dict "context" .context "component" .component) | nindent 12 }}
{{- end }}
{{- end -}}

{{/*
Topology spread constraints with the pod's selector labels defaulted in.
Usage: {{ include "dnpm.topologySpreadConstraints" (dict "context" $ "component" "backend" "constraints" .Values.<component>.topologySpreadConstraints) }}
*/}}
{{- define "dnpm.topologySpreadConstraints" -}}
{{- $out := list -}}
{{- range .constraints -}}
{{- $c := . -}}
{{- if not $c.labelSelector -}}
{{- $c = merge (dict "labelSelector" (dict "matchLabels" (include "dnpm.matchLabels" (dict "context" $.context "component" $.component) | fromYaml))) $c -}}
{{- end -}}
{{- $out = append $out $c -}}
{{- end -}}
{{- toYaml $out -}}
{{- end -}}

{{/*
Render a pod-level securityContext map without its "enabled" key.
Usage: {{ include "dnpm.podSecurityContext" .Values.<component>.podSecurityContext }}
*/}}
{{- define "dnpm.podSecurityContext" -}}
{{- omit . "enabled" | toYaml -}}
{{- end -}}

{{/*
Render a container-level securityContext map without its "enabled" key.
Usage: {{ include "dnpm.containerSecurityContext" .Values.<component>.containerSecurityContext }}
*/}}
{{- define "dnpm.containerSecurityContext" -}}
{{- omit . "enabled" | toYaml -}}
{{- end -}}

{{/*
Storage class honoring the global default.
*/}}
{{- define "dnpm.storageClass" -}}
{{- $class := .persistence.storageClass -}}
{{- if and .global .global.defaultStorageClass -}}
{{- $class = .global.defaultStorageClass -}}
{{- end -}}
{{- if $class }}
storageClassName: {{ $class | quote }}
{{- end }}
{{- end -}}
