{{/*
Name of the HTTPRoute of an `httpRoutes` entry. One definition for chart.httproute,
which renders it, and chart.agentgatewaypolicy, which targets it by that name.
Expects:
- .cmp: the component name
- .key: the entry's key in httpRoutes
*/}}
{{- define "common.httproute.entryName" -}}
{{- include "common.cmp.dns" (printf "%s-%s-httproute" .cmp .key) -}}
{{- end -}}

{{/*
Render the rules of an HTTPRoute.
Expects:
- .hr: the route spec (httpRoute or an httpRoutes entry)
- .svcName: default backend Service name
- .defaultPort: default backend port
*/}}
{{- define "common.httproute.rules" -}}
{{- $hr := .hr }}
{{- $svcName := .svcName }}
{{- $defaultPort := .defaultPort }}
{{- $noPort := printf "component '%s': set httpRoute port. None of its ports is named `http`, so there is no default backend port" $svcName }}
rules:
{{- if $hr.rules }}
{{- include "common.requireItems" (dict "path" (printf "component '%s': httpRoute rules" $svcName) "list" $hr.rules) }}
{{- range $hr.rules }}
{{- include "common.requireItems" (dict "path" (printf "component '%s': httpRoute filters" $svcName) "list" .filters) }}
  -
    {{- with .name }}
    name: {{ . | quote }}
    {{- end }}
    {{- with .matches }}
    matches:
      {{- toYaml . | nindent 6 }}
    {{- end }}
    {{- with .filters }}
    filters:
      {{- toYaml . | nindent 6 }}
    {{- end }}
    {{- $hasRedirect := false }}
    {{- range .filters }}
    {{- if eq .type "RequestRedirect" }}{{- $hasRedirect = true }}{{- end }}
    {{- end }}
    {{- if not $hasRedirect }}
    backendRefs:
    {{- if .backendRefs }}
      {{- toYaml .backendRefs | nindent 6 }}
    {{- else }}
      {{- if not (or .port $defaultPort) }}{{ fail $noPort }}{{- end }}
      - name: {{ $svcName }}
        port: {{ int (default $defaultPort .port) }}
    {{- end }}
    {{- end }}
    {{- with .timeouts }}
    timeouts:
      {{- toYaml . | nindent 6 }}
    {{- end }}
    {{- /* Any other rule field (retry, sessionPersistence, ...) as written. */}}
    {{- with omit . "name" "matches" "filters" "backendRefs" "timeouts" "port" }}
    {{- toYaml . | nindent 4 }}
    {{- end }}
{{- end }}
{{- else }}
{{- if not $defaultPort }}{{ fail $noPort }}{{- end }}
  - backendRefs:
      - name: {{ $svcName }}
        port: {{ $defaultPort }}
{{- end }}
{{- end -}}
