{{/*
=============================================================================
RBAC TEMPLATE
Per-component (auto-binds to the component's ServiceAccount) and top-level
(.Values.rbac map; freeform).

Per-component shapes:
  <component>.rbac.role.rules                 → Role + RoleBinding (in release ns)
  <component>.rbacCluster.clusterRole.rules   → ClusterRole + ClusterRoleBinding

Top-level shape:
  rbac:
    <name>:
      kind: Role | ClusterRole
      rules: [...]
      subjects: [...]      # optional; if omitted, no binding emitted
      namespace: <ns>      # optional; only for kind: Role
=============================================================================
*/}}

{{/*
Render a Role/ClusterRole and its companion *Binding.

Parameters:
  kind        — "Role" or "ClusterRole"
  name        — metadata.name for both objects
  bindingName — metadata.name for the binding (defaults to .name)
  namespace   — optional, only emitted for kind=Role
  labelCtx    — labelCtx dict
  rules       — list of rule objects
  subjects    — list of binding subjects (skip binding when empty)
*/}}
{{- define "chart._rbac.pair" }}
{{- $kind := required "chart._rbac.pair: kind required" .kind -}}
{{- $name := required "chart._rbac.pair: name required" .name -}}
{{- $bindingName := default $name .bindingName -}}
{{- $bindingKind := printf "%sBinding" $kind -}}
{{- $emitNamespace := and (eq $kind "Role") .namespace }}
{{- $defaults := dict }}
{{- if and (eq $kind "ClusterRole") (eq (include "common.deployTool" .root) "argocd") }}
{{- $defaults = dict "argocd.argoproj.io/sync-options" "Prune=false" }}
{{- end }}
{{- $ann := include "common.metadata.annotations" (dict "root" .root "defaults" $defaults "annotations" (default dict .annotations)) | trim }}
---
apiVersion: rbac.authorization.k8s.io/v1
kind: {{ $kind }}
metadata:
  name: {{ $name }}
  labels:
    {{- include "common.labels" .labelCtx | nindent 4 }}
  {{- if $ann }}
  annotations:
    {{- $ann | nindent 4 }}
  {{- end }}
  {{- if $emitNamespace }}
  namespace: {{ .namespace }}
  {{- end }}
rules: {{ toYaml .rules | nindent 2 }}
{{- if .subjects }}
---
apiVersion: rbac.authorization.k8s.io/v1
kind: {{ $bindingKind }}
metadata:
  name: {{ $bindingName }}
  labels:
    {{- include "common.labels" .labelCtx | nindent 4 }}
  {{- if $ann }}
  annotations:
    {{- $ann | nindent 4 }}
  {{- end }}
  {{- if $emitNamespace }}
  namespace: {{ .namespace }}
  {{- end }}
roleRef:
  apiGroup: rbac.authorization.k8s.io
  kind: {{ $kind }}
  name: {{ $name }}
subjects:
  {{- range $s := .subjects }}
  - {{ toYaml $s | nindent 4 | trim }}
  {{- end }}
{{- end }}
{{- end }}

{{- define "chart.rbac" }}
{{- include "chart.rbac.component" . }}
{{- include "chart.rbac.shared" . }}
{{- end }}

{{/* The component's own Role and ClusterRole, bound to its ServiceAccount. */}}
{{- define "chart.rbac.component" }}
{{- $svc := include "common.appName" . | trim }}
{{- $cmp := include "common.componentName" . | trim }}
{{- $env := include "common.environment" . | trim }}
{{- $componentValues := include "common.component.values" . | fromYaml }}
{{- $labelCtx := dict "svc" $svc "cmp" $cmp "env" $env "Values" .Values "Release" .Release "Chart" .Chart }}
{{- $saName := include "common.serviceAccountName" (dict "component" $componentValues "fallback" $cmp) }}
{{- $saSubject := list (dict "kind" "ServiceAccount" "name" $saName "namespace" $.Release.Namespace) }}

{{- if and (include "common.rbac.declared" $componentValues) (not (include "common.serviceAccount.exists" $componentValues)) }}
{{- fail (printf "component '%s': rbac needs a ServiceAccount to bind to, but serviceAccount.create (or enabled) is false. Set serviceAccount.name to the one it runs as" $cmp) }}
{{- end }}

{{- /* Per-component namespaced Role + RoleBinding. */ -}}
{{- with $componentValues.rbac }}
{{- with .role }}
{{- include "chart._rbac.pair" (dict
    "kind" "Role"
    "name" $cmp
    "labelCtx" $labelCtx
    "rules" .rules
    "subjects" $saSubject
    "annotations" (dig "annotations" dict .)
    "root" $) }}
{{- end }}
{{- end }}

{{- /* Per-component cluster-scoped ClusterRole + ClusterRoleBinding. Without the
       namespace in the name, the same chart in two namespaces shares one binding
       and the last release takes it from the other. 3.0 makes it the default. */ -}}
{{- $clusterRoleName := printf "%s-%s" $svc $cmp }}
{{- if dig "global" "compat" "namespacedClusterRoles" false (omit (default dict .Values)) }}
{{- $clusterRoleName = printf "%s-%s" $clusterRoleName .Release.Namespace }}
{{- end }}
{{- with $componentValues.rbacCluster }}
{{- with .clusterRole }}
{{- include "chart._rbac.pair" (dict
    "kind" "ClusterRole"
    "name" $clusterRoleName
    "labelCtx" $labelCtx
    "rules" .rules
    "subjects" $saSubject
    "annotations" (dig "annotations" dict .)
    "root" $) }}
{{- end }}
{{- end }}

{{- end }}

{{/* Top-level rbac map (freeform). */}}
{{- define "chart.rbac.shared" }}
{{- $svc := include "common.appName" . | trim }}
{{- $cmp := include "common.componentName" . | trim }}
{{- $env := include "common.environment" . | trim }}
{{- $labelCtx := dict "svc" $svc "cmp" $cmp "env" $env "Values" .Values "Release" .Release "Chart" .Chart }}
{{- $values := omit (default dict .Values) -}}
{{- range $name, $val := dig "rbac" dict $values }}
{{- if kindIs "invalid" $val }}{{ continue }}{{- end }}
{{- include "chart._rbac.pair" (dict
    "kind" (default "Role" $val.kind)
    "name" $name
    "namespace" (default "" $val.namespace)
    "labelCtx" $labelCtx
    "rules" $val.rules
    "subjects" $val.subjects
    "annotations" (dig "annotations" dict $val)
    "root" $) }}
{{- end }}
{{- end }}
