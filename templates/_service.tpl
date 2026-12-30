{{/*
=============================================================================
SERVICE TEMPLATE
This template renders a standard Kubernetes Service with common configuration.
=============================================================================
*/}}

{{/*
Render the `spec.ports` list of a Service.

`mode` controls which optional fields are emitted:
- "full"     — main Service: appProtocol.
- "simple"   — extraServices / headless: no appProtocol.
A NodePort `serviceConfig` adds its nodePorts in either mode.

Usage:
  {{ include "chart.service.ports" (dict "ports" $ports "serviceConfig" $serviceConfig "mode" "full") }}
*/}}
{{- define "chart.service.ports" -}}
{{- $ports := .ports -}}
{{- $serviceConfig := default dict .serviceConfig -}}
{{- $mode := default "full" .mode -}}
{{- range $name, $port := $ports }}
    {{- $servicePort := $port }}
    {{- $targetPort := $name }}
    {{- $protocol := "TCP" }}
    {{- $appProtocol := "" }}
    {{- if kindIs "map" $port }}
      {{- $servicePort = include "common.ports.servicePort" (dict "port" $port) }}
      {{- $protocol = default "TCP" $port.protocol }}
      {{- $appProtocol = default "" $port.appProtocol }}
      {{- if hasKey $port "targetPort" }}
        {{- $targetPort = $port.targetPort }}
      {{- else if hasKey $port "containerPort" }}
        {{- $targetPort = $port.containerPort }}
      {{- end }}
    {{- end }}
    {{- if not $servicePort }}
      {{- fail (printf "Port definition for %s must provide a numeric value (or servicePort/port/containerPort in map form)" $name) }}
    {{- end }}
    - name: {{ $name }}
      port: {{ $servicePort | int }}
      targetPort: {{ $targetPort }}
      protocol: {{ $protocol }}
      {{- if $appProtocol }}
      appProtocol: {{ $appProtocol | quote }}
      {{- end }}
      {{- if and (eq (default "" $serviceConfig.type) "NodePort") $serviceConfig.nodePorts (hasKey $serviceConfig.nodePorts $name) }}
      nodePort: {{ index $serviceConfig.nodePorts $name }}
      {{- end }}
{{- end -}}
{{- end -}}

{{/*
Optional spec fields of the main Service and of each extraServices entry that
precede `ports`.
Usage: {{- include "chart.service.options" $serviceConfig }}
*/}}
{{- define "chart.service.options" }}
  {{- with .clusterIP }}
  clusterIP: {{ . }}
  {{- end }}
  {{- with .sessionAffinity }}
  sessionAffinity: {{ . }}
  {{- end }}
  {{- with .sessionAffinityConfig }}
  sessionAffinityConfig: {{ toYaml . | nindent 4 }}
  {{- end }}
  {{- with .internalTrafficPolicy }}
  internalTrafficPolicy: {{ . }}
  {{- end }}
  {{- with .externalTrafficPolicy }}
  externalTrafficPolicy: {{ . }}
  {{- end }}
  {{- with .ipFamilyPolicy }}
  ipFamilyPolicy: {{ . }}
  {{- end }}
  {{- with .ipFamilies }}
  ipFamilies: {{ toYaml . | nindent 4 }}
  {{- end }}
  {{- with .publishNotReadyAddresses }}
  publishNotReadyAddresses: {{ . }}
  {{- end }}
  {{- with .trafficDistribution }}
  trafficDistribution: {{ . | quote }}
  {{- end }}
{{- end }}

{{/*
Optional spec fields that follow `selector`: who can reach the Service from outside.
Usage: {{- include "chart.service.exposure" $serviceConfig }}
*/}}
{{- define "chart.service.exposure" }}
  {{- with .externalIPs }}
  externalIPs: {{ toYaml . | nindent 4 }}
  {{- end }}
  {{- with .loadBalancerIP }}
  loadBalancerIP: {{ . }}
  {{- end }}
  {{- with .loadBalancerSourceRanges }}
  loadBalancerSourceRanges: {{ toYaml . | nindent 4 }}
  {{- end }}
  {{- with .loadBalancerClass }}
  loadBalancerClass: {{ . | quote }}
  {{- end }}
{{- end }}

{{- define "chart.service" }}
{{- $svc := include "common.appName" . | trim }}
{{- $cmp := include "common.componentName" . | trim }}
{{- $env := include "common.environment" . | trim }}
{{- $componentValues := index .Values (include "common.cmp.valuesKey" .cmp) | default dict }}
{{- if kindIs "bool" $componentValues.service }}{{- fail (printf "component '%s': service must be a map. To leave the Service out, set service.enabled: false" $cmp) }}{{- end }}
{{- $serviceConfig := default dict $componentValues.service }}
{{- $ports := $componentValues.ports | default dict }}
{{- if ne (dig "enabled" true $serviceConfig) false }}
---
{{- /* label/render context; canonical shape: common.workload.context.doc */ -}}
{{- $labelCtx := dict "svc" $svc "cmp" $cmp "env" $env "Values" .Values "Release" .Release "Chart" .Chart }}
{{- if not $ports }}
{{ fail "No ports defined for service. Please define at least one port in the component values." }}
{{- else }}

apiVersion: v1
kind: Service
metadata:
  name: {{ $cmp }}
  labels:
    {{- include "common.labels" $labelCtx | nindent 4 }}
  {{- $ann := include "common.metadata.annotations" (dict "root" $ "annotations" (dig "annotations" dict $serviceConfig)) | trim }}
  {{- if $ann }}
  annotations:
    {{- $ann | nindent 4 }}
  {{- end }}
spec:
  type: {{ dig "type" "ClusterIP" $serviceConfig }}
  {{- include "chart.service.options" $serviceConfig }}
  ports:
  {{- include "chart.service.ports" (dict "ports" $ports "serviceConfig" $serviceConfig "mode" "full") }}
  selector:
    {{- include "common.labels.matchLabels" $labelCtx | nindent 4 }}
  {{- include "chart.service.exposure" $serviceConfig }}

{{- /* Sibling Service objects via service.extraServices: { name -> overrides }. */ -}}
{{- range $extraName, $extra := dig "extraServices" dict $serviceConfig }}
{{- if kindIs "invalid" $extra }}{{ continue }}{{- end }}
---
apiVersion: v1
kind: Service
metadata:
  name: {{ include "common.safeName" (dict "name" (printf "%s-%s" $cmp $extraName)) | trim }}
  labels:
    {{- include "common.labels" $labelCtx | nindent 4 }}
    helm-common-chart/extra-service: {{ $extraName | quote }}
  {{- $extraAnn := include "common.metadata.annotations" (dict "root" $ "annotations" (dig "annotations" dict $extra)) | trim }}
  {{- if $extraAnn }}
  annotations:
    {{- $extraAnn | nindent 4 }}
  {{- end }}
spec:
  {{- $type := $extra.type | default "ClusterIP" }}
  type: {{ $type }}
  {{- /* Kubernetes rejects these on a ClusterIP Service, and this chart used to ignore them. */ -}}
  {{- if eq $type "ClusterIP" }}
  {{- $extra = omit $extra "externalTrafficPolicy" "loadBalancerIP" "loadBalancerSourceRanges" "loadBalancerClass" }}
  {{- end }}
  {{- include "chart.service.options" $extra }}
  ports:
  {{- $extraPorts := $extra.ports | default $ports }}
  {{- include "chart.service.ports" (dict "ports" $extraPorts "serviceConfig" $extra "mode" "simple") }}
  selector:
    {{- include "common.labels.matchLabels" $labelCtx | nindent 4 }}
  {{- include "chart.service.exposure" $extra }}
{{- end }}
{{ end }}
{{- end }}
{{- end }}

{{/*
Headless service template
Usage: {{ include "chart.service.headless" (dict "svc" "service-name" "cmp" "component" "Values" .Values) }}
*/}}
{{- define "chart.service.headless" }}
---
{{- $svc := include "common.appName" . | trim }}
{{- $cmp := include "common.componentName" . | trim }}
{{- $env := include "common.environment" . | trim }}
{{- $componentValues := index .Values (include "common.cmp.valuesKey" .cmp) | default dict }}
{{- $serviceConfig := default dict (default dict $componentValues.service).headless }}
{{- $ports := $componentValues.ports | default dict }}
{{- /* label/render context; canonical shape: common.workload.context.doc */ -}}
{{- $labelCtx := dict "svc" $svc "cmp" (include "common.safeName" (dict "name" $cmp) | trim) "env" $env "Values" .Values "Release" .Release "Chart" .Chart }}
{{- if not $ports }}
{{ fail "No ports defined for service. Please define at least one port in the component values." }}
{{- else }}

apiVersion: v1
kind: Service
metadata:
  name: {{ printf "%s-headless" (include "common.safeName" (dict "name" $cmp "maxLength" 54) | trim) }}
  labels:
    {{- include "common.labels" $labelCtx | nindent 4 }}
    service.kubernetes.io/headless: "true"
  {{- $ann := include "common.metadata.annotations" (dict "root" $ "annotations" (dig "annotations" dict $serviceConfig)) | trim }}
  {{- if $ann }}
  annotations:
    {{- $ann | nindent 4 }}
  {{- end }}
spec:
  type: ClusterIP
  clusterIP: None
  ports:
  {{- include "chart.service.ports" (dict "ports" $componentValues.ports "mode" "simple") }}
  selector:
    {{- include "common.labels.matchLabels" $labelCtx | nindent 4 }}
  publishNotReadyAddresses: {{ default false $serviceConfig.publishNotReadyAddresses }}
{{ end }}
{{- end }}
