{{- define "chart.statefulset" }}
---
{{- $svc := include "common.appName" . | trim }}
{{- $cmp := include "common.componentName" . | trim }}
{{- $env := include "common.environment" . | trim }}
{{- $componentValues := index .Values (include "common.cmp.valuesKey" .cmp) | default dict }}
{{- /* label/render context; canonical shape: common.workload.context.doc */ -}}
{{- $labelCtx := dict "svc" $svc "cmp" (include "common.safeName" (dict "name" $cmp) | trim) "env" $env "Values" .Values "Release" .Release "Chart" .Chart }}
{{- /* Kubernetes rejects any update to spec.volumeClaimTemplates on an existing
       StatefulSet ("spec: Forbidden"). The full common.labels set includes
       helm.sh/chart and app.kubernetes.io/version, both of which change on every
       chart/appVersion bump, so using it here fails every bump's `helm upgrade`.
       Gate the stable subset behind global.compat.stableVolumeClaimTemplateLabels
       (default false) -- see docs/values-reference.md. */ -}}
{{- $stableVct := dig "global" "compat" "stableVolumeClaimTemplateLabels" false (omit (default dict .Values)) -}}
{{- $vctLabels := ternary (include "common.labels.matchLabels" $labelCtx) (include "common.labels" $labelCtx) $stableVct }}
apiVersion: apps/v1
kind: StatefulSet
metadata:
  name: {{ include "common.safeName" (dict "name" $cmp) | trim }}
  labels:
    {{- include "common.labels" $labelCtx | nindent 4 }}
  {{- include "common.workload.annotations" (dict "root" . "component" $componentValues) }}
spec:
  serviceName: {{ default (printf "%s-headless" (include "common.safeName" (dict "name" $cmp "maxLength" 54) | trim)) $componentValues.serviceName | quote }}
  updateStrategy:
    {{- if kindIs "map" $componentValues.updateStrategy }}
    {{- toYaml $componentValues.updateStrategy | nindent 4 }}
    {{- else }}
    type: {{ default "RollingUpdate" $componentValues.updateStrategy | quote }}
    {{- end }}
  podManagementPolicy: {{ default "OrderedReady" $componentValues.podManagementPolicy | quote }}
  minReadySeconds: {{ default 0 $componentValues.minReadySeconds }}
  {{- if not (or (include "common.enabled" $componentValues.scaling) (include "common.enabled" $componentValues.hpa)) }}
  {{- /* Defaults apply only when unset/null: `default`/`with` would also discard an explicit 0. */}}
  replicas: {{ ternary 1 (int $componentValues.replicas) (kindIs "invalid" $componentValues.replicas) }}
  {{- end }}
  {{- if not (kindIs "invalid" $componentValues.revisionHistoryLimit) }}
  revisionHistoryLimit: {{ $componentValues.revisionHistoryLimit }}
  {{- end }}
  {{- with $componentValues.persistentVolumeClaimRetentionPolicy }}
  persistentVolumeClaimRetentionPolicy: {{ toYaml . | nindent 4 }}
  {{- end }}
  {{- with $componentValues.ordinals }}
  ordinals: {{ toYaml . | nindent 4 }}
  {{- end }}
  selector:
    matchLabels:
      {{- include "common.labels.matchLabels" $labelCtx | nindent 6 }}
  template:
    metadata:
      labels:
        {{- include "common.labels.pod" $labelCtx | nindent 8 }}
      {{- $podAnn := include "common.podAnnotations" $componentValues | trim }}
      {{- $configChecksum := include "common.configChecksum" (dict "root" $ "component" $componentValues "cmp" $cmp) | trim }}
      {{- include "common.podTemplate.annotations" (dict "configChecksum" $configChecksum "podAnnotations" $podAnn) }}
    spec:
      {{- include "common.workload.podSpec" (merge (dict
        "root" $
        "component" $componentValues
        "svc" $svc
        "cmp" $cmp
        "env" $env
        "persistenceAsClaimTemplate" true
      ) (include "common.workload.fullToggles" . | fromYaml)) | nindent 6 }}
  {{- with $componentValues.persistence }}
  volumeClaimTemplates:
    {{- if kindIs "map" . }}
    - metadata:
        name: {{ default "data" .name }}
        labels:
          {{- $vctLabels | nindent 10 }}
        {{- if .annotations }}
        annotations: {{ include "common.annotations" . | trim | nindent 10 }}
        {{- end }}
      spec: {{ include "common.pvc.spec" . | nindent 8 }}
    {{- else if kindIs "slice" . }}
    {{- range $vol := . }}
    - metadata:
        name: {{ required "Volume name is required" $vol.name }}
        labels:
          {{- $vctLabels | nindent 10 }}
        {{- if $vol.annotations }}
        annotations: {{ include "common.annotations" $vol | trim | nindent 10 }}
        {{- end }}
      spec: {{ include "common.pvc.spec" $vol | nindent 8 }}
    {{- end }}
    {{- end }}
  {{- end }}
{{- end }}
