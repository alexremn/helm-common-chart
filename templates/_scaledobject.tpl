{{/*
=============================================================================
SCALEDOBJECT TEMPLATE
This template renders a KEDA ScaledObject for autoscaling Kubernetes resources.
=============================================================================
*/}}

{{- define "chart.scaledobject" }}
{{- $componentPath := include "common.cmp.valuesKey" .cmp }}
{{- if hasKey .Values $componentPath }}
{{- $componentValues := index .Values $componentPath }}
{{- if include "common.enabled" $componentValues.scaling }}
{{- if include "common.enabled" $componentValues.hpa }}
{{- fail (printf "Component '%s' has both .hpa and .scaling set. Pick one — chart.hpa (native HPA) or chart.scaledobject (KEDA)." .cmp) }}
{{- end }}
---
{{- $svc := include "common.appName" . | trim }}
{{- $cmp := include "common.componentName" . | trim }}
{{- $env := include "common.environment" . | trim }}
{{- $scaleConfig := $componentValues.scaling }}
{{- include "common.requireItems" (dict "path" (printf "component '%s': scaling.triggers" $cmp) "list" $scaleConfig.triggers) }}
{{- $labelCtx := dict "svc" $svc "cmp" $cmp "env" $env "Values" .Values "Release" .Release "Chart" .Chart }}
{{- /* If pausedReplicaCount is set, fold it into $scaleConfig.annotations BEFORE
       the metadata block emits. Keeps the original whitespace pattern intact
       (common.annotations emits nothing when there are no annotations) so existing
       renders without pausedReplicaCount stay byte-identical. */ -}}
{{- $effectiveAnn := dig "annotations" dict $scaleConfig -}}
{{- if not (has $scaleConfig.pausedReplicaCount (list nil "")) -}}
  {{- $effectiveAnn = mergeOverwrite (deepCopy $effectiveAnn) (dict "autoscaling.keda.sh/paused-replicas" (include "common.toString" $scaleConfig.pausedReplicaCount)) -}}
{{- end }}

apiVersion: keda.sh/v1alpha1
kind: ScaledObject
metadata:
  name: {{ $cmp }}
  labels:
    {{- include "common.labels" $labelCtx | nindent 4 }}
  {{- $ann := include "common.metadata.annotations" (dict "root" $ "annotations" $effectiveAnn) | trim }}
  {{- if $ann }}
  annotations:
    {{- $ann | nindent 4 }}
  {{- end }}
spec:
  scaleTargetRef:
    name: {{ $cmp }}
    {{- with $scaleConfig.apiVersion }}
    apiVersion: {{ . }}
    {{- end }}
    kind: {{ coalesce $scaleConfig.kind $componentValues.workloadKind "Deployment" }}
  pollingInterval: {{ default 30 $scaleConfig.pollingInterval }}
  cooldownPeriod: {{ ternary 180 $scaleConfig.cooldownPeriod (has $scaleConfig.cooldownPeriod (list nil "")) }}
  minReplicaCount: {{ dig "min" 1 $scaleConfig }}
  maxReplicaCount: {{ dig "max" 1 $scaleConfig }}
  {{- if hasKey $scaleConfig "idleReplicaCount" }}
  {{- /* KEDA's webhook (CheckReplicaCountBoundsAreValid) requires
         idleReplicaCount < minReplicaCount, else the ScaledObject is rejected
         at admission. Fail at render so a clear message points at the input. */ -}}
  {{- $min := int (dig "min" 1 $scaleConfig) }}
  {{- if not (gt $min (int $scaleConfig.idleReplicaCount)) }}
  {{- fail (printf "component '%s': scaling.min (%d) must be strictly greater than scaling.idleReplicaCount (%v) — KEDA requires idle < min for scale-to-zero" .cmp $min $scaleConfig.idleReplicaCount) }}
  {{- end }}
  idleReplicaCount: {{ $scaleConfig.idleReplicaCount }}
  {{- end }}
  advanced:
    {{- with $scaleConfig.horizontalPodAutoscalerConfig }}
    horizontalPodAutoscalerConfig: {{ toYaml . | nindent 6 }}
    {{- end }}
    restoreToOriginalReplicaCount: {{ default false $scaleConfig.restoreToOriginalReplicaCount }}
    {{- with $scaleConfig.scalingModifiers }}
    scalingModifiers: {{ toYaml . | nindent 6 }}
    {{- end }}
  {{- /* A fallback is a replica count someone has to choose: without one, KEDA
         keeps the HPA at its current size while a trigger fails. KEDA rejects
         a fallback when EVERY trigger is cpu/memory. */ -}}
  {{- $nonResourceTrigger := false }}
  {{- range $scaleConfig.triggers }}
  {{- if not (or (eq .type "cpu") (eq .type "memory")) }}{{- $nonResourceTrigger = true }}{{- end }}
  {{- end }}
  {{- $fallback := $scaleConfig.fallback }}
  {{- if and $nonResourceTrigger (not (and (kindIs "invalid" $fallback) (kindIs "invalid" $scaleConfig.failureThreshold))) }}
  {{- if not (kindIs "map" $fallback) }}{{ $fallback = dict "replicas" (ternary 1 $fallback (kindIs "invalid" $fallback)) }}{{- end }}
  {{- $_ := required (printf "component '%s': scaling.fallback.replicas is required" .cmp) $fallback.replicas }}
  fallback: {{ toYaml (mergeOverwrite (dict "failureThreshold" (default 3 $scaleConfig.failureThreshold)) $fallback) | nindent 4 }}
  {{- end }}
  triggers:
    {{- include "common.keda.triggers" (dict "root" $ "component" $componentValues) | nindent 4 }}
{{- end }}
{{- end }}
{{- end }}
