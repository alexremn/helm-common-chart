{{/*
=============================================================================
CRONJOB TEMPLATE
This template renders a Kubernetes CronJob with standard configuration.
=============================================================================
*/}}

{{- define "chart.cronjob" -}}
---
{{- $svc := include "common.appName" . | trim }}
{{- $cmp := include "common.componentName" . | trim }}
{{- $env := include "common.environment" . | trim }}
{{- $componentValues := index (default dict .Values.cronjobs) (include "common.cmp.valuesKey" .cmp) | default dict }}
{{- /* label/render context; canonical shape: common.workload.context.doc */ -}}
{{- $labelCtx := dict "svc" $svc "cmp" $cmp "env" $env "Values" .Values "Release" .Release "Chart" .Chart }}

apiVersion: batch/v1
kind: CronJob
metadata:
  {{- /* Kubernetes caps a CronJob name at 52: it appends 11 characters per Job. */}}
  name: {{ include "common.safeName" (dict "name" $cmp "maxLength" 52) | trim }}
  labels:
    {{- include "common.labels" $labelCtx | nindent 4 }}
  {{- include "common.workload.annotations" (dict "root" . "component" $componentValues) }}
spec:
  schedule: {{ (required "Schedule expression is required" $componentValues.schedule) | quote }}
  concurrencyPolicy: {{ default "Forbid" $componentValues.concurrencyPolicy | quote }}
  {{- /* Fall back to 1 only when unset or null: `default` would also replace an explicit 0. */}}
  {{- $successfulLimit := $componentValues.successfulJobsHistoryLimit }}
  {{- $failedLimit := $componentValues.failedJobsHistoryLimit }}
  successfulJobsHistoryLimit: {{ ternary 1 (int $successfulLimit) (kindIs "invalid" $successfulLimit) }}
  failedJobsHistoryLimit: {{ ternary 1 (int $failedLimit) (kindIs "invalid" $failedLimit) }}
  {{- with $componentValues.startingDeadlineSeconds }}
  startingDeadlineSeconds: {{ include "common.toString" . }}
  {{- end }}
  {{- with $componentValues.suspend }}
  suspend: {{ . }}
  {{- end }}
  {{- with $componentValues.timeZone }}
  timeZone: {{ . | quote }}
  {{- end }}
  jobTemplate:
    {{- $jobAnn := include "common.annotations" (dict "annotations" (dig "jobAnnotations" dict $componentValues)) | trim }}
    {{- if $jobAnn }}
    metadata:
      annotations:
        {{- $jobAnn | nindent 8 }}
    {{- end }}
    spec:
      {{- with $componentValues.activeDeadlineSeconds }}
      activeDeadlineSeconds: {{ include "common.toString" . }}
      {{- end }}
      backoffLimit: {{ default 0 $componentValues.backoffLimit | int }}
      {{- /* 0 is meaningful (delete the Job as soon as it finishes): test for unset/null, not falsy. */}}
      {{- if not (kindIs "invalid" $componentValues.ttlSecondsAfterFinished) }}
      ttlSecondsAfterFinished: {{ include "common.toString" $componentValues.ttlSecondsAfterFinished }}
      {{- end }}
      {{- with $componentValues.podFailurePolicy }}
      podFailurePolicy: {{ toYaml . | nindent 8 }}
      {{- end }}
      template:
        metadata:
          labels:
            {{- include "common.labels.pod" $labelCtx | nindent 12 }}
          {{- $podAnn := include "common.podAnnotations" $componentValues | trim }}
          {{- if $podAnn }}
          annotations:
            {{- $podAnn | nindent 12 }}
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
          ) | nindent 10 }}
{{- end -}}
