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
{{- if $componentValues.scaling }}
{{- if $componentValues.hpa }}
{{- fail (printf "Component '%s' has both .hpa and .scaling set. Pick one — chart.hpa (native HPA) or chart.scaledobject (KEDA)." .cmp) }}
{{- end }}
---
{{- $svc := include "common.appName" . | trim }}
{{- $cmp := include "common.componentName" . | trim }}
{{- $env := include "common.environment" . | trim }}
{{- $scaleConfig := $componentValues.scaling }}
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
    {{- with $scaleConfig.kind }}
    kind: {{ . }}
    {{- else }}
    kind: Deployment
    {{- end }}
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
  {{- /* KEDA's CheckFallbackValid rejects a fallback block when EVERY trigger is
         cpu/memory (those scalers have no fallback semantics). Emit fallback only
         when at least one trigger is not cpu/memory. */ -}}
  {{- $nonResourceTrigger := false }}
  {{- range $scaleConfig.triggers }}
  {{- if not (or (eq .type "cpu") (eq .type "memory")) }}{{- $nonResourceTrigger = true }}{{- end }}
  {{- end }}
  {{- if $nonResourceTrigger }}
  fallback:
    failureThreshold: {{ default 3 $scaleConfig.failureThreshold }}
    {{- /* 1 only when unset/null: `default` would also replace an explicit fallback of 0. */}}
    replicas: {{ ternary 1 $scaleConfig.fallback (kindIs "invalid" $scaleConfig.fallback) }}
  {{- end }}
  triggers:
  {{- range $scaleConfig.triggers }}
  {{- if eq .type "cron" }}
    - type: cron
      metadata:
        timezone: {{ default "Etc/UTC" .timezone | quote }}
        start: {{ .start | quote }}
        end: {{ .stop | quote }}
        {{- if not (kindIs "invalid" .desiredReplicas) }}
        desiredReplicas: {{ include "common.toString" .desiredReplicas | quote }}
        {{- end }}
  {{- else if eq .type "prometheus" }}
    - type: prometheus
      metadata:
        serverAddress: {{ required "scaling.triggers[].type=prometheus requires serverAddress on the trigger, or global.prometheusEndpoint, to be set" (.serverAddress | default (dig "global" "prometheusEndpoint" "" (omit $.Values))) | quote }}
        {{- if not (kindIs "invalid" .threshold) }}
        threshold: {{ include "common.toString" .threshold | quote }}
        {{- end }}
        {{- /* F2: scope tpl context to Values/Release/Chart + componentValues
               instead of leaking the full chart root via `$`. */}}
        {{- $tplEnabled := eq (include "common.tpl.enabled" (dict "root" $ "component" $componentValues)) "true" }}
        query: {{ if $tplEnabled }}{{ tpl .query (dict "Values" $.Values "Release" $.Release "Chart" $.Chart "componentValues" $componentValues) | quote }}{{ else }}{{ .query | quote }}{{ end }}
        {{- with .authModes }}
        authModes: {{ . | quote }}
        {{- end }}
        {{- with .unsafeSsl }}
        unsafeSsl: {{ . | quote }}
        {{- end }}
        {{- /* KEDA defaults to true, so an explicit false must survive. */}}
        {{- if not (has .ignoreNullValues (list nil "")) }}
        ignoreNullValues: {{ .ignoreNullValues | quote }}
        {{- end }}
  {{- else if eq .type "redis" }}
    - type: redis
      metadata:
        listName: {{ .listName | quote }}
        {{- if not (kindIs "invalid" .listLength) }}
        listLength: {{ include "common.toString" .listLength | quote }}
        {{- end }}
        addressFromEnv: {{ default "REDIS_HOST" .hostEnv | quote }}
        {{- /* KEDA's CRD types triggers[].metadata as map[string]string, so an
               unquoted `true` renders a YAML boolean and the API server rejects
               the whole ScaledObject. Every other key here is already quoted. */}}
        enableTLS: {{ ternary .enableTLS (default "true" .enableTLS) (kindIs "bool" .enableTLS) | quote }}
        usernameFromEnv: {{ default "REDIS_USERNAME" .usernameEnv | quote }}
        passwordFromEnv: {{ default "REDIS_PASSWORD" .passwordEnv | quote }}
        {{- with .dbIndex }}
        dbIndex: {{ . | quote }}
        {{- end }}
  {{- else if eq .type "cpu" }}
    - type: cpu
      metadata:
        {{- if not (kindIs "invalid" .value) }}
        value: {{ include "common.toString" .value | quote }}
        {{- end }}
  {{- else if eq .type "memory" }}
    - type: memory
      metadata:
        {{- if not (kindIs "invalid" .value) }}
        value: {{ include "common.toString" .value | quote }}
        {{- end }}
  {{- else if eq .type "kafka" }}
    - type: kafka
      metadata:
        bootstrapServers: {{ .bootstrapServers | quote }}
        consumerGroup: {{ .consumerGroup | quote }}
        topic: {{ .topic | quote }}
        {{- if not (kindIs "invalid" .lagThreshold) }}
        lagThreshold: {{ include "common.toString" .lagThreshold | quote }}
        {{- end }}
        {{- with .offsetResetPolicy }}
        offsetResetPolicy: {{ . | quote }}
        {{- end }}
  {{- else if eq .type "rabbitmq" }}
    - type: rabbitmq
      metadata:
        queueName: {{ .queueName | quote }}
        host: {{ .host | quote }}
        {{- with .queueLength }}
        queueLength: {{ include "common.toString" . | quote }}
        {{- end }}
        {{- with .vhostName }}
        vhostName: {{ . | quote }}
        {{- end }}
  {{- else }}
    - type: {{ .type }}
      metadata:
      {{- range $key, $value := .metadata }}
        {{- if not (kindIs "invalid" $value) }}
        {{ $key }}: {{ include "common.toString" $value | quote }}
        {{- end }}
      {{- end }}
  {{- end }}
  {{- /* These are siblings of `type:` within the trigger sequence item, so they
         indent to 6 — the column `metadata:` sits at. At 4 they fell outside
         the item and the rendered manifest failed to parse. */ -}}
  {{- with .authenticationRef }}
      authenticationRef: {{ toYaml . | nindent 8 }}
  {{- end }}
  {{- with .name }}
      name: {{ . }}
  {{- end }}
  {{- with .metricType }}
      metricType: {{ . }}
  {{- end }}
  {{- with .extraConfig }}
      {{ toYaml . | nindent 6 }}
  {{- end }}
  {{- end }}
{{- end }}
{{- end }}
{{- end }}
