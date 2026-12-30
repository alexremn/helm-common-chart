{{/*
=============================================================================
VERTICAL POD AUTOSCALER TEMPLATE
Renders a VPA targeting the component's Deployment by default. The VPA
operator must be installed in the cluster.
=============================================================================
*/}}

{{- define "chart.vpa" }}
{{- $svc := include "common.appName" . | trim }}
{{- $cmp := include "common.componentName" . | trim }}
{{- $env := include "common.environment" . | trim }}
{{- $componentValues := index .Values (include "common.cmp.valuesKey" .cmp) | default dict }}
{{- $vpa := $componentValues.vpa | default dict }}
{{- $labelCtx := dict "svc" $svc "cmp" $cmp "env" $env "Values" .Values "Release" .Release "Chart" .Chart }}
{{- if include "common.enabled" $vpa }}
---
apiVersion: autoscaling.k8s.io/v1
kind: VerticalPodAutoscaler
metadata:
  name: {{ $cmp }}
  labels:
    {{- include "common.labels" $labelCtx | nindent 4 }}
  {{- if $vpa.annotations }}
  annotations: {{ include "common.annotations" $vpa | trim | nindent 4 }}
  {{- end }}
spec:
  {{- $targetRef := default dict $vpa.targetRef }}
  targetRef:
    apiVersion: {{ default "apps/v1" $targetRef.apiVersion }}
    kind: {{ coalesce $targetRef.kind $componentValues.workloadKind "Deployment" }}
    name: {{ default $cmp $targetRef.name }}
  {{- with $vpa.updatePolicy }}
  updatePolicy: {{ toYaml . | nindent 4 }}
  {{- end }}
  {{- with $vpa.resourcePolicy }}
  resourcePolicy: {{ toYaml . | nindent 4 }}
  {{- end }}
  {{- with $vpa.recommenders }}
  recommenders: {{ toYaml . | nindent 4 }}
  {{- end }}
{{- end }}
{{- end }}
