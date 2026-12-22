{{/*
=============================================================================
PODMONITOR TEMPLATES
This file contains templates for Prometheus Operator PodMonitor resources.
=============================================================================
*/}}

{{/*
Handle port selection for podMonitor
Uses explicit configuration if available, otherwise tries to smartly select a port
*/}}
{{- define "podMonitor.getMetricsPort" -}}
{{- $componentValues := . }}
{{- $default := "metrics" }}
{{- $resolved := "" }}
{{- if and $componentValues.podMonitor $componentValues.podMonitor.portName }}
  {{- $resolved = $componentValues.podMonitor.portName }}
{{- else if and $componentValues.ports (hasKey $componentValues.ports "metrics") }}
  {{- $resolved = $default }}
{{- else if and $componentValues.ports (hasKey $componentValues.ports "prometheus") }}
  {{- $resolved = "prometheus" }}
{{- else if $componentValues.ports }}
  {{- $resolved = keys $componentValues.ports | sortAlpha | first }}
{{- else }}
  {{- $resolved = $default }}
{{- end }}
{{- /* If the component declares ports, the resolved name MUST be one of
       them — otherwise the PodMonitor is silently broken (Prometheus
       sees a "target down" but the chart accepts the resource). */ -}}
{{- if and $componentValues.ports (not (hasKey $componentValues.ports $resolved)) }}
  {{- fail (printf "podMonitor: resolved port name %q not in component ports %v. Set podMonitor.portName to one of the listed names." $resolved (keys $componentValues.ports | sortAlpha)) }}
{{- end }}
{{ $resolved }}
{{- end -}}

{{/*
Handle path selection for podMonitor
*/}}
{{- define "podMonitor.getMetricsPath" -}}
{{- $componentValues := . }}
{{- if and $componentValues.podMonitor $componentValues.podMonitor.path }}
{{ $componentValues.podMonitor.path }}
{{- else }}
{{ "/metrics" }}
{{- end }}
{{- end -}}

{{/*
Main PodMonitor template
*/}}
{{- define "chart.podmonitor" }}
{{- $svc := include "common.appName" . | trim }}
{{- $cmp := include "common.componentName" . | trim }}
{{- $env := include "common.environment" . | trim }}
{{- $componentValues := index .Values (include "common.cmp.valuesKey" .cmp) | default dict }}
{{- $pmConfig := $componentValues.podMonitor | default dict }}
{{- if and $pmConfig (ne (dig "enabled" true $pmConfig) false) }}
{{- if and $componentValues.serviceMonitor (ne (dig "enabled" true $componentValues.serviceMonitor) false) }}
{{- fail (printf "Component '%s' has both podMonitor and serviceMonitor enabled — pick one." $cmp) }}
{{- end }}
---
{{- $labelCtx := dict "svc" $svc "cmp" $cmp "env" $env "Values" .Values "Release" .Release "Chart" .Chart }}

apiVersion: monitoring.coreos.com/v1
kind: PodMonitor
metadata:
  name: {{ $cmp }}
  labels:
    {{- $labels := default dict $pmConfig.labels }}
    {{- with (dig "global" "monitoring" "releaseLabel" "" (omit (default dict .Values))) }}
    {{- $labels = mergeOverwrite (dict "release" .) $labels }}
    {{- end }}
    {{- include "common.labels" (merge (dict "extraLabels" $labels) $labelCtx) | nindent 4 }}
  {{- $ann := include "common.metadata.annotations" (dict "root" $ "annotations" (dig "annotations" dict $pmConfig)) | trim }}
  {{- if $ann }}
  annotations:
    {{- $ann | nindent 4 }}
  {{- end }}
spec:
  selector:
    matchLabels:
      {{- include "common.labels.matchLabelsWith" (dict "context" $labelCtx "extra" $pmConfig.selectorMatchLabels) | nindent 6 }}
  podMetricsEndpoints:
  {{- if $componentValues.podMonitor.endpoints }}
  {{- range $endpoint := $componentValues.podMonitor.endpoints }}
    - interval: {{ default "1m" $endpoint.interval }}
      path: {{ default "/metrics" $endpoint.path }}
      port: {{ required "podMonitor endpoint requires a port name" $endpoint.port | quote }}
      {{- /* These default to true in the operator, so an explicit false must survive. */}}
      {{- range $key := list "filterRunning" "followRedirects" "honorTimestamps" }}
      {{- if not (has (index $endpoint $key) (list nil "")) }}
      {{ $key }}: {{ index $endpoint $key }}
      {{- end }}
      {{- end }}
      {{- with $endpoint.scheme }}
      scheme: {{ . }}
      {{- end }}
      {{- with $endpoint.scrapeTimeout }}
      scrapeTimeout: {{ . }}
      {{- end }}
      {{- with $endpoint.honorLabels }}
      honorLabels: {{ . }}
      {{- end }}
      {{- $epProfileRelabelings := index (include "common.profile.defaults" $ | fromYaml) (include "common.profile" (dict "root" $ "component" $componentValues)) "podMonitor" "metricRelabelings" -}}
      {{- include "common.prometheus.metricRelabelings" (dict "explicit" $endpoint.metricRelabelings "profile" $epProfileRelabelings) }}
      {{- with $endpoint.relabelings }}
      relabelings: {{ toYaml . | nindent 8 }}
      {{- end }}
      {{- with $endpoint.tlsConfig }}
      tlsConfig: {{ toYaml . | nindent 8 }}
      {{- end }}
  {{- end }}
  {{- else }}
    - filterRunning: {{ ternary true $pmConfig.filterRunning (has $pmConfig.filterRunning (list nil "")) }}
      followRedirects: {{ ternary true $pmConfig.followRedirects (has $pmConfig.followRedirects (list nil "")) }}
      interval: {{ default "1m" $componentValues.podMonitor.interval }}
      path: {{ include "podMonitor.getMetricsPath" $componentValues | trim }}
      port: {{ include "podMonitor.getMetricsPort" $componentValues | trim | quote }}
      {{- with $componentValues.podMonitor.scheme }}
      scheme: {{ . }}
      {{- end }}
      {{- with $componentValues.podMonitor.scrapeTimeout }}
      scrapeTimeout: {{ . }}
      {{- end }}
      {{- with $componentValues.podMonitor.honorLabels }}
      honorLabels: {{ . }}
      {{- end }}
      {{- if not (has $pmConfig.honorTimestamps (list nil "")) }}
      honorTimestamps: {{ $pmConfig.honorTimestamps }}
      {{- end }}
      {{- /* Profile metricRelabelings are stored as a verbatim YAML string
             (see common.profile.defaults) so the rails default emits byte-identically
             to the v1.3.1 hardcoded text. Empty string under generic/python/go means
             no default metricRelabelings are emitted. */ -}}
      {{- $profileRelabelings := index (include "common.profile.defaults" $ | fromYaml) (include "common.profile" (dict "root" $ "component" $componentValues)) "podMonitor" "metricRelabelings" -}}
      {{- include "common.prometheus.metricRelabelings" (dict "explicit" $componentValues.podMonitor.metricRelabelings "profile" $profileRelabelings) }}
      {{- with $componentValues.podMonitor.relabelings }}
      relabelings: {{ toYaml . | nindent 8 }}
      {{- end }}
      {{- with $componentValues.podMonitor.tlsConfig }}
      tlsConfig: {{ toYaml . | nindent 8 }}
      {{- end }}
  {{- end }}
  {{- if hasKey $componentValues.podMonitor "namespaceSelector" }}
  namespaceSelector: {{ toYaml $componentValues.podMonitor.namespaceSelector | nindent 4 }}
  {{- else }}
  namespaceSelector:
    matchNames:
      - {{ $.Release.Namespace }}
  {{- end }}
  {{- with $componentValues.podMonitor.attachMetadata }}
  attachMetadata: {{ toYaml . | nindent 4 }}
  {{- end }}
  {{- with $componentValues.podMonitor.sampleLimit }}
  sampleLimit: {{ . }}
  {{- end }}
  {{- with $componentValues.podMonitor.targetLimit }}
  targetLimit: {{ . }}
  {{- end }}
  {{- with $componentValues.podMonitor.labelLimit }}
  labelLimit: {{ . }}
  {{- end }}
  {{- with $componentValues.podMonitor.labelNameLengthLimit }}
  labelNameLengthLimit: {{ . }}
  {{- end }}
  {{- with $componentValues.podMonitor.labelValueLengthLimit }}
  labelValueLengthLimit: {{ . }}
  {{- end }}
  {{- with $componentValues.podMonitor.jobLabel }}
  jobLabel: {{ . }}
  {{- end }}
  {{- with $componentValues.podMonitor.podTargetLabels }}
  podTargetLabels: {{ toYaml . | nindent 4 }}
  {{- end }}
  {{- with $componentValues.podMonitor.extraConfig }}
    {{ toYaml . | nindent 2 }}
  {{- end }}
{{- end -}}
{{- end -}}
