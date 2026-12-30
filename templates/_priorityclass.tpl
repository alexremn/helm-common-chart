{{/*
=============================================================================
PRIORITYCLASS TEMPLATE
Renders one cluster-scoped PriorityClass per entry in .Values.priorityClasses.

Usage: {{ include "chart.priorityclass" (dict "Values" .Values "Release" .Release "Chart" .Chart "cmp" "web") }}
=============================================================================
*/}}

{{- define "chart.priorityclass" }}
{{- $svc := include "common.appName" . | trim }}
{{- $env := include "common.environment" . | trim }}
{{- $labelCtx := dict "svc" $svc "cmp" "" "env" $env "Values" .Values "Release" .Release "Chart" .Chart }}
{{- $values := omit (default dict .Values) }}
{{- range $name, $val := dig "priorityClasses" dict $values }}
{{- if kindIs "invalid" $val }}{{ continue }}{{- end }}
---
apiVersion: scheduling.k8s.io/v1
kind: PriorityClass
metadata:
  name: {{ $name }}
  labels:
    {{- include "common.labels" $labelCtx | nindent 4 }}
  {{- $defaults := dict }}
  {{- if eq (include "common.deployTool" $) "argocd" }}
  {{- $defaults = dict "argocd.argoproj.io/sync-options" "Prune=false" }}
  {{- end }}
  {{- $ann := include "common.metadata.annotations" (dict "root" $ "defaults" $defaults "annotations" (dig "annotations" dict $val)) | trim }}
  {{- if $ann }}
  annotations:
    {{- $ann | nindent 4 }}
  {{- end }}
value: {{ include "common.toString" (required (printf "priorityClasses entry %q must set value" $name) $val.value) }}
globalDefault: {{ default false $val.globalDefault }}
{{- with $val.description }}
description: {{ . | quote }}
{{- end }}
{{- with $val.preemptionPolicy }}
preemptionPolicy: {{ . }}
{{- end }}
{{- end }}
{{- end }}
