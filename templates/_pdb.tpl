{{/*
=============================================================================
POD DISRUPTION BUDGET TEMPLATE
This template renders a Kubernetes PodDisruptionBudget to manage disruptions
during voluntary disruptions like upgrades.
=============================================================================
*/}}

{{- define "chart.pdb" }}
{{- $svc := include "common.appName" . | trim }}
{{- $cmp := include "common.componentName" . | trim }}
{{- $env := include "common.environment" . | trim }}
{{- $componentValues := index .Values (include "common.cmp.valuesKey" .cmp) | default dict }}
{{- $pdbConfig := $componentValues.pdb | default dict }}
{{- if ne (dig "enabled" true $pdbConfig) false }}
---
{{- $values := omit (default dict .Values) }}
{{- $labelCtx := dict "svc" $svc "cmp" $cmp "env" $env "Values" .Values "Release" .Release "Chart" .Chart }}

apiVersion: policy/v1
kind: PodDisruptionBudget
metadata:
  name: {{ $cmp }}
  labels:
    {{- include "common.labels" $labelCtx | nindent 4 }}
  {{- $ann := include "common.metadata.annotations" (dict "root" $ "annotations" (dig "annotations" dict $pdbConfig)) | trim }}
  {{- if $ann }}
  annotations:
    {{- $ann | nindent 4 }}
  {{- end }}
spec:
  {{- /* Precedence: component minAvailable > component maxUnavailable >
         global.pdb.minAvailable > global.pdb.maxUnavailable > 25%.
         minAvailable/maxUnavailable are mutually exclusive in the PDB spec. */ -}}
  {{- if hasKey $pdbConfig "minAvailable" }}
  minAvailable: {{ $pdbConfig.minAvailable }}
  {{- else if hasKey $pdbConfig "maxUnavailable" }}
  maxUnavailable: {{ $pdbConfig.maxUnavailable }}
  {{- else if ne (dig "global" "pdb" "minAvailable" nil $values) nil }}
  minAvailable: {{ dig "global" "pdb" "minAvailable" nil $values }}
  {{- else }}
  {{- /* Not coalesce/default: both skip an explicit 0. */}}
  {{- $maxUnavailable := dig "global" "pdb" "maxUnavailable" nil $values }}
  maxUnavailable: {{ ternary "25%" $maxUnavailable (has $maxUnavailable (list nil "")) }}
  {{- end }}
  selector:
    matchLabels:
      {{- include "common.labels.matchLabelsWith" (dict "context" $labelCtx "extra" $pdbConfig.selectorMatchLabels) | nindent 6 }}
  {{- with $pdbConfig.unhealthyPodEvictionPolicy }}
  unhealthyPodEvictionPolicy: {{ . }}
  {{- end }}
{{- end }}
{{- end -}}
