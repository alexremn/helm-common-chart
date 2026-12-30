{{/*
=============================================================================
SCALEDJOB TEMPLATE
Renders a KEDA ScaledJob: one Job per unit of work in a queue, for work that
must not be interrupted by a scale-down. The component lives under
`scaledJobs`, with the pod and Job keys of `jobs` and the `scaling` of a
ScaledObject.

Usage: {{ include "chart.scaledjob" (dict "Values" .Values "Release" .Release "Chart" .Chart "cmp" "encode") }}
=============================================================================
*/}}

{{- define "chart.scaledjob" }}
{{- $svc := include "common.appName" . | trim }}
{{- $cmp := include "common.componentName" . | trim }}
{{- $env := include "common.environment" . | trim }}
{{- $componentValues := index (default dict .Values.scaledJobs) (include "common.cmp.valuesKey" .cmp) | default dict }}
{{- $scaling := $componentValues.scaling | default dict }}
{{- $labelCtx := dict "svc" $svc "cmp" $cmp "env" $env "Values" .Values "Release" .Release "Chart" .Chart }}
{{- if ne (dig "enabled" true $scaling) false }}
{{- if not $scaling.triggers }}
{{- fail (printf "scaledJobs.%s.scaling.triggers is required" $cmp) }}
{{- end }}
{{- include "common.requireItems" (dict "path" (printf "scaledJobs.%s.scaling.triggers" $cmp) "list" $scaling.triggers) }}
{{- if not (kindIs "invalid" $scaling.pausedReplicaCount) }}
{{- fail (printf "scaledJobs.%s.scaling.pausedReplicaCount: a ScaledJob has no replica count. To pause it, set scaling.annotations: {autoscaling.keda.sh/paused: \"true\"}" $cmp) }}
{{- end }}
---
apiVersion: keda.sh/v1alpha1
kind: ScaledJob
metadata:
  name: {{ $cmp }}
  labels:
    {{- include "common.labels" $labelCtx | nindent 4 }}
  {{- include "common.workload.annotations" (dict "root" . "component" $componentValues "extra" $scaling.annotations) }}
spec:
  pollingInterval: {{ default 30 $scaling.pollingInterval }}
  minReplicaCount: {{ dig "min" 0 $scaling }}
  maxReplicaCount: {{ dig "max" 1 $scaling }}
  {{- range $key := list "successfulJobsHistoryLimit" "failedJobsHistoryLimit" }}
  {{- $limit := index $componentValues $key }}
  {{ $key }}: {{ ternary 1 (int $limit) (kindIs "invalid" $limit) }}
  {{- end }}
  {{- with $scaling.envSourceContainerName }}
  envSourceContainerName: {{ . | quote }}
  {{- end }}
  {{- with $scaling.scalingStrategy }}
  scalingStrategy: {{ toYaml . | nindent 4 }}
  {{- end }}
  {{- with $scaling.rollout }}
  rollout: {{ toYaml . | nindent 4 }}
  {{- end }}
  jobTargetRef:
    backoffLimit: {{ default 0 $componentValues.backoffLimit | int }}
    {{- range $key := list "activeDeadlineSeconds" "ttlSecondsAfterFinished" "completions" "parallelism" }}
    {{- $value := index $componentValues $key }}
    {{- if not (kindIs "invalid" $value) }}
    {{- $number := include "common.toString" $value }}
    {{- if not (regexMatch "^[0-9]+$" $number) }}{{ fail (printf "scaledJobs.%s.%s must be a whole number, got %q" $cmp $key $number) }}{{- end }}
    {{ $key }}: {{ $number }}
    {{- end }}
    {{- end }}
    {{- with $componentValues.completionMode }}
    completionMode: {{ . | quote }}
    {{- end }}
    {{- with $componentValues.podFailurePolicy }}
    podFailurePolicy: {{ toYaml . | nindent 6 }}
    {{- end }}
    template:
      metadata:
        labels:
          {{- include "common.labels.pod" $labelCtx | nindent 10 }}
        {{- $podAnn := include "common.podAnnotations" $componentValues | trim }}
        {{- if $podAnn }}
        annotations:
          {{- $podAnn | nindent 10 }}
        {{- end }}
      spec:
        {{- include "common.workload.podSpec" (dict
          "root" $
          "component" $componentValues
          "svc" $svc
          "cmp" $cmp
          "env" $env
          "includePriorityClassName" true
          "restartPolicy" (default "Never" $componentValues.restartPolicy)
        ) | nindent 8 }}
  triggers:
    {{- include "common.keda.triggers" (dict "root" $ "component" $componentValues) | nindent 4 }}
{{- end }}
{{- end }}
