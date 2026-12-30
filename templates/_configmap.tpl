{{/*
=============================================================================
CONFIGMAP TEMPLATE
This template renders a Kubernetes ConfigMap with environment-specific configuration.

Usage: {{ include "chart.configmap" (dict "svc" "app-name" "cmp" "component" "Values" .Values) }}
=============================================================================
*/}}

{{- define "config.dict.common" }}{{- end }}
{{- define "config.dict.default" }}{{- end }}
{{- define "config.dict.production" }}{{- end }}
{{- define "config.dict.prod" }}{{- end }}
{{- define "config.dict.staging" }}{{- end }}
{{- define "config.dict.review" }}{{- end }}
{{- define "config.dict.demo" }}{{- end }}
{{- define "config.dict.dev" }}{{- end }}
{{- define "config.dict.sandbox" }}{{- end }}

{{/*
Returns the list of environments where pre-install hook annotations
should be added. Default: empty list (no hook annotation).
Consumers opt in via `global.hooks.preInstallEnvironments: [staging, prod]`.
*/}}
{{- define "config.annotations.default" -}}
{{- $env := .env -}}
{{- $values := omit (default dict .Values) -}}
{{- $tool := include "common.deployTool" . -}}
{{- $hookEnvs := dig "global" "hooks" "preInstallEnvironments" (list) $values -}}
{{- $hooksEnabled := dig "global" "hooks" "enabled" nil $values -}}
{{- $hookWanted := and (ne $hooksEnabled false) (has $env $hookEnvs) -}}
{{- $weight := dig "global" "ordering" "configWeight" (dig "werf" "configWeight" "-1" $values) $values -}}
{{- if $hookWanted }}{{- $weight = dig "global" "hooks" "weight" "-5" $values }}{{- end }}
{{- /* ArgoCD reinterprets helm.sh/hook as a PreSync hook: the object leaves
       the Application's desired state (no diff, no selfHeal, no prune) and the
       default BeforeHookCreation policy deletes and recreates it every sync.
       Translate the ordering intent to a sync-wave instead. */ -}}
{{- if and $hookWanted (ne $tool "argocd") }}
helm.sh/hook: pre-install,pre-upgrade
helm.sh/hook-weight: {{ $weight | quote }}
{{- else }}
{{- $ordering := include "common.annotations.ordering" (dict "root" . "weight" $weight) | trim }}
{{- if $ordering }}
{{ $ordering }}
{{- end }}
{{- end }}
{{- end -}}

{{/*
Render the shared ConfigMap header (separator, apiVersion, kind,
metadata.name, labels, annotations).

`annotations` is optional: a dict of user-supplied annotations, merged with
chart-wide `global.annotations` and the chart-emitted ordering/hook defaults
into ONE map via `common.metadata.annotations` — a caller can override a
default key or add its own (e.g. argocd.argoproj.io/sync-wave) without
producing a duplicate mapping key.

Usage:
  {{- include "chart._configmap.header" (dict
        "name" $name
        "labelCtx" $labelCtx
        "env" $env
        "annotations" (dig "annotations" dict $val)
        "Values" .Values) }}
*/}}
{{- define "chart._configmap.header" -}}
---
apiVersion: v1
kind: ConfigMap
metadata:
  name: {{ .name }}
  labels:
    {{- include "common.labels" .labelCtx | nindent 4 }}
  {{- $defaults := include "config.annotations.default" (dict "env" .env "Values" .Values) | trim }}
  {{- $ann := include "common.metadata.annotations" (dict "root" . "defaults" $defaults "annotations" (default dict .annotations)) | trim }}
  {{- if $ann }}
  annotations:
    {{- $ann | nindent 4 }}
  {{- end }}
{{- end -}}

{{/*
The config.dict.<env> template of the consumer's chart, or nothing.

`include` fails on a template that does not exist and Helm cannot test for one,
so this goes through `tpl` with an empty define of the same name: Go keeps a
template that already has a body, and an environment without one adds nothing.
*/}}
{{- define "config.dict.environment" -}}
{{- $name := printf "config.dict.%s" .env -}}
{{- tpl (printf "{{ define %q }}{{ end }}{{ include %q . }}" $name $name) .root -}}
{{- end -}}

{{- define "chart.configmap" }}
{{- $svc := include "common.appName" . | trim }}
{{- $cmp := include "common.componentName" . | trim }}
{{- $env := include "common.environment" . | trim }}
{{- $componentValue := index .Values (include "common.cmp.valuesKey" .cmp) | default dict }}
{{- $labelCtx := dict "svc" $svc "cmp" $cmp "env" $env "Values" .Values "Release" .Release "Chart" .Chart }}

{{- if not (kindIs "invalid" .Values.configs) }}
{{- range $name, $val := .Values.configs }}
{{- if kindIs "invalid" $val }}{{ continue }}{{- end }}
{{ include "chart._configmap.header" (dict "name" $name "labelCtx" $labelCtx "env" $env "annotations" (dig "annotations" dict $val) "Values" $.Values) }}
{{- if $val.immutable }}
immutable: true
{{- end }}
data:
{{- /* F2: scope tpl context to Values/Release/Chart + this configmap's
       componentValues instead of leaking the full chart root via `$`. */ -}}
{{- $tplCtx := dict "Values" $.Values "Release" $.Release "Chart" $.Chart "componentValues" $val }}
{{- $tplEnabled := eq (include "common.tpl.enabled" (dict "root" $ "component" $val)) "true" }}
{{- range $key, $value := $val.data }}
{{- if kindIs "invalid" $value }}
{{- fail (printf "configs.%s.data.%s is null: a ConfigMap value must be a string, and an unset one would ship to every pod as the literal \"<nil>\"" $name $key) }}
{{- end }}
  {{ $key }}: {{ if $tplEnabled }}{{ tpl (include "common.toString" $value) $tplCtx | quote }}{{ else }}{{ include "common.toString" $value | quote }}{{ end }}
{{- end }}
{{- if and (or $val.fromFiles $val.binaryFromFiles) (not $.Files) }}
{{- fail (printf "configs.%s: fromFiles/binaryFromFiles read files from your chart, so every chart.* include that renders or checksums this ConfigMap needs \"Files\" .Files in its dict" $name) }}
{{- end }}
{{- range $glob := $val.fromFiles | default list }}
{{- $files := $.Files.Glob $glob }}
{{- if not $files }}{{ fail (printf "configs.%s.fromFiles: %q matches no file in the chart" $name $glob) }}{{- end }}
{{- range $path, $content := $files }}
  {{- /* YAML takes the indentation from the first line, so when that one is indented it has to be stated. */}}
  {{ base $path }}: |{{ if regexMatch "^\\n* " (toString $content) }}2{{ end }}
    {{- $content | toString | nindent 4 }}
{{- end }}
{{- end }}
{{- if $val.binaryFromFiles }}
binaryData:
{{- range $glob := $val.binaryFromFiles }}
{{- $files := $.Files.Glob $glob }}
{{- if not $files }}{{ fail (printf "configs.%s.binaryFromFiles: %q matches no file in the chart" $name $glob) }}{{- end }}
{{- range $path, $content := $files }}
  {{ base $path }}: {{ $content | toString | b64enc | quote }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}
{{- else }}
{{- include "chart._configmap.header" (dict "name" $cmp "labelCtx" $labelCtx "env" $env "annotations" (default dict $componentValue.configmap).annotations "Values" .Values) }}
data:
{{- $commonConfig := include "config.dict.common" . | default "" | trim }}
{{- $envConfig := include "config.dict.environment" (dict "root" . "env" $env) | trim }}
{{- $own := dict }}
{{- if and $componentValue.configmap (hasKey $componentValue.configmap "data") }}
  {{- /* F2: scope tpl context to Values/Release/Chart + componentValues
         instead of leaking the full chart root via `$`. */ -}}
  {{- $tplCtx := dict "Values" $.Values "Release" $.Release "Chart" $.Chart "componentValues" $componentValue }}
  {{- $tplEnabled := eq (include "common.tpl.enabled" (dict "root" $ "component" $componentValue)) "true" }}
  {{- range $key, $value := $componentValue.configmap.data }}
  {{- if kindIs "invalid" $value }}
  {{- fail (printf "%s.configmap.data.%s is null: a ConfigMap value must be a string, and an unset one would ship to every pod as the literal \"<nil>\"" $cmp $key) }}
  {{- end }}
  {{- $value = include "common.toString" $value }}
  {{- if $tplEnabled }}{{ $value = tpl $value $tplCtx }}{{- end }}
  {{- $_ := set $own $key $value }}
  {{- end }}
{{- end }}
{{- /* Three layers, the later one wins. They are merged only when a key repeats:
       otherwise the text goes out as written, which keeps the config checksum
       (and so the pods) still. Text that fromYaml rejects, or reads only up to a
       `---`, also goes out as written, for Helm to reject. The newline is what
       `trim` took from a trailing block value. */ -}}
{{- $merged := dict }}
{{- $repeated := false }}
{{- $invalid := regexMatch "(?m)^---" (printf "%s\n%s" $commonConfig $envConfig) }}
{{- range $layer := list (fromYaml (printf "%s\n" $commonConfig)) (fromYaml (printf "%s\n" $envConfig)) $own }}
  {{- if regexMatch "^error (converting|unmarshaling) " (toString $layer.Error) }}{{ $invalid = true }}{{- end }}
  {{- range $key, $value := $layer }}
  {{- if hasKey $merged $key }}{{ $repeated = true }}{{- end }}
  {{- $_ := set $merged $key $value }}
  {{- end }}
{{- end }}
{{- if and $repeated (not $invalid) }}
  {{- toYaml $merged | nindent 2 }}
{{- else }}
{{- if ne $commonConfig "" }}
  {{ $commonConfig | nindent 2 }}
{{- end }}
{{- if ne $envConfig "" }}
  {{ $envConfig | nindent 2 }}
{{- end }}
{{- range $key, $value := $own }}
  {{ $key }}: {{ $value | quote }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Create a ConfigMap specifically for binary data
Usage: {{ include "chart.binaryConfigmap" (dict "svc" "app-name" "cmp" "component" "Values" .Values) }}
*/}}
{{/*
Lowercase canonical alias (matches chart.configmap casing).
`chart.binaryConfigmap` (camelCase) is retained as a deprecated alias for one minor.
*/}}
{{- define "chart.binaryconfigmap" -}}
{{- include "chart.binaryConfigmap" . -}}
{{- end -}}

{{- define "chart.binaryConfigmap" }}
{{- $svc := include "common.appName" . | trim }}
{{- $cmp := include "common.componentName" . | trim }}
{{- $env := include "common.environment" . | trim }}
{{- $componentValue := index .Values (include "common.cmp.valuesKey" .cmp) | default dict }}
{{- /* label/render context; canonical shape: common.workload.context.doc */ -}}
{{- $labelCtx := dict "svc" $svc "cmp" $cmp "env" $env "Values" .Values "Release" .Release "Chart" .Chart }}
{{- if and $componentValue.configmap (hasKey $componentValue.configmap "binaryData") }}
{{- include "chart._configmap.header" (dict "name" (printf "%s-files" $cmp) "labelCtx" $labelCtx "env" $env "annotations" (default dict $componentValue.configmap).annotations "Values" .Values) }}
binaryData:
  {{- range $key, $value := $componentValue.configmap.binaryData }}
  {{ $key }}: {{ $value | quote }}
  {{- end }}
{{- end }}
{{- end -}}
