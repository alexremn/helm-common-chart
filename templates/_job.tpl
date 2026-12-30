{{/*
=============================================================================
JOB TEMPLATE
This template renders a Kubernetes Job with common configuration.
=============================================================================
*/}}

{{- define "chart.job" }}
---
{{- $svc := include "common.appName" . | trim }}
{{- $cmp := include "common.componentName" . | trim }}
{{- $env := include "common.environment" . | trim }}
{{- $componentValues := index (default dict .Values.jobs) (include "common.cmp.valuesKey" .cmp) | default dict }}
{{- /* label/render context; canonical shape: common.workload.context.doc */ -}}
{{- $labelCtx := dict "svc" $svc "cmp" $cmp "env" $env "Values" .Values "Release" .Release "Chart" .Chart }}

apiVersion: batch/v1
kind: Job
metadata:
  name: {{ $cmp }}
  labels:
    {{- include "common.labels" $labelCtx | nindent 4 }}
  {{- /* Under ArgoCD a Job is an ordinary tracked resource: its spec.template
         is immutable, so the first change fails the apply, and when nothing
         changed the completed Job already matches desired state and never
         re-runs. A hook with BeforeHookCreation fixes both, and a plain Helm
         upgrade has the same problem and the same fix. */ -}}
  {{- $jobExtra := dict }}
  {{- $hook := dig "hook" "" $componentValues }}
  {{- $tool := include "common.deployTool" . }}
  {{- if and $hook (ne $tool "werf") }}
  {{- $helmHooks := dict "PreSync" "pre-install,pre-upgrade" "Sync" "" "PostSync" "post-install,post-upgrade" "Skip" "" }}
  {{- if not (hasKey $helmHooks $hook) }}
  {{- fail (printf "Unknown jobs.%s.hook %q. Valid values: PreSync, Sync, PostSync, Skip." $cmp $hook) }}
  {{- end }}
  {{- $deletePolicy := dig "hookDeletePolicy" "BeforeHookCreation" $componentValues }}
  {{- $weight := $componentValues.hookWeight }}
  {{- if and (eq $tool "argocd") (ne $hook "Skip") }}
  {{- $_ := set $jobExtra "argocd.argoproj.io/hook" $hook }}
  {{- $_ := set $jobExtra "argocd.argoproj.io/hook-delete-policy" $deletePolicy }}
  {{- if not (kindIs "invalid" $weight) }}{{ $_ := set $jobExtra "argocd.argoproj.io/sync-wave" (include "common.toString" $weight) }}{{- end }}
  {{- else if and (eq $tool "generic") (index $helmHooks $hook) }}
  {{- $_ := set $jobExtra "helm.sh/hook" (index $helmHooks $hook) }}
  {{- /* BeforeHookCreation -> before-hook-creation */}}
  {{- $_ := set $jobExtra "helm.sh/hook-delete-policy" (regexReplaceAll "([a-z])([A-Z])" $deletePolicy "${1}-${2}" | lower) }}
  {{- if not (kindIs "invalid" $weight) }}{{ $_ := set $jobExtra "helm.sh/hook-weight" (include "common.toString" $weight) }}{{- end }}
  {{- /* helm.sh/* annotations written by hand win. */}}
  {{- range $key, $_ := $componentValues.annotations }}{{ $jobExtra = omit $jobExtra $key }}{{- end }}
  {{- end }}
  {{- end }}
  {{- include "common.workload.annotations" (dict "root" . "component" $componentValues "extra" $jobExtra) }}
spec:
  backoffLimit: {{ default 0 $componentValues.backoffLimit | int }}
  {{- with $componentValues.activeDeadlineSeconds }}
  activeDeadlineSeconds: {{ include "common.toString" . }}
  {{- end }}
  {{- /* 0 is meaningful (delete the Job as soon as it finishes): test for unset/null, not falsy. */}}
  {{- if not (kindIs "invalid" $componentValues.ttlSecondsAfterFinished) }}
  ttlSecondsAfterFinished: {{ include "common.toString" $componentValues.ttlSecondsAfterFinished }}
  {{- end }}
  {{- with $componentValues.completions }}
  completions: {{ . }}
  {{- end }}
  {{- with $componentValues.parallelism }}
  parallelism: {{ . }}
  {{- end }}
  {{- with $componentValues.completionMode }}
  completionMode: {{ . }}
  {{- end }}
  {{- with $componentValues.podFailurePolicy }}
  podFailurePolicy: {{ toYaml . | nindent 4 }}
  {{- end }}
  {{- with $componentValues.suspend }}
  suspend: {{ . }}
  {{- end }}
  {{- with $componentValues.manualSelector }}
  manualSelector: {{ . }}
  {{- end }}
  {{- with $componentValues.selector }}
  selector: {{ toYaml . | nindent 4 }}
  {{- end }}
  template:
    metadata:
      labels:
        {{- include "common.labels.pod" $labelCtx | nindent 8 }}
      {{- $podAnn := include "common.podAnnotations" $componentValues | trim }}
      {{- if $podAnn }}
      annotations:
        {{- $podAnn | nindent 8 }}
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
      ) | nindent 6 }}
{{- end }}
