{{/*
=============================================================================
WHOLE CHART
Renders everything the values declare, so a chart needs one template:

  {{ include "chart.all" . }}

Workloads are the top-level maps with a `workloadKind` (Deployment, StatefulSet
or DaemonSet); jobs, cronjobs and scaledJobs are read from their own maps. A
component gets the objects its values ask for. Shared objects (configs,
secrets, prometheusRules, ...) are rendered once, labelled as component
"shared". `enabled: false` on a component leaves all of it out.

Do not call the other chart.* entrypoints next to this one: every object would
be rendered twice.
=============================================================================
*/}}

{{- define "chart.all" -}}
{{- $shared := dict "Values" .Values "Release" .Release "Chart" .Chart "Files" .Files "cmp" "shared" }}
{{- if .Values.configs }}
{{ include "chart.configmap" $shared }}
{{- end }}
{{ include "chart.extsecret" $shared }}
{{ include "chart.secret" $shared }}
{{ include "chart.priorityclass" $shared }}
{{ include "chart.triggerauth" $shared }}
{{ include "chart.rbac.shared" $shared }}
{{ include "chart.networkpolicy.shared" $shared }}
{{ include "chart.prometheusrule" $shared }}
{{- $kinds := list "Deployment" "StatefulSet" "DaemonSet" }}
{{- $identities := list }}
{{- range $key, $conf := .Values }}
{{- if kindIs "map" $conf }}
{{- if and $conf.workloadKind (ne (toString $conf.enabled) "false") }}
{{- $kind := $conf.workloadKind }}
{{- if not (has $kind $kinds) }}
{{- fail (printf "%s.workloadKind %q is unknown. Valid values: %s" $key $kind (join ", " $kinds)) }}
{{- end }}
{{- $ctx := dict "Values" $.Values "Release" $.Release "Chart" $.Chart "Files" $.Files "cmp" $key "omitDisabled" true }}
{{- include "chart.all.requireKey" (dict "ctx" $ctx "path" $key) }}
{{- $identities = append $identities $key }}
{{ include "chart.all.identity" (dict "ctx" $ctx "component" $conf) }}
{{- if not $.Values.configs }}
{{- $dicts := print (include "config.dict.common" $ctx) (include "config.dict.environment" (dict "root" $ctx "env" (include "common.environment" $ctx | trim))) | trim }}
{{- if or $dicts (default dict $conf.configmap).data }}
{{ include "chart.configmap" $ctx }}
{{- end }}
{{- end }}
{{- if $conf.configmap }}
{{ include "chart.binaryconfigmap" $ctx }}
{{- end }}
{{- if ne $kind "StatefulSet" }}
{{- /* A StatefulSet claims its volumes itself. Without a size the PVC exists already. */}}
{{- $sized := list }}
{{- range $pvc := ternary $conf.persistence (list $conf.persistence) (kindIs "slice" $conf.persistence) }}
{{- if $pvc }}{{- if $pvc.size }}{{ $sized = append $sized $pvc }}{{- end }}{{- end }}
{{- end }}
{{- if $sized }}
{{- $claims := ternary $sized (first $sized) (kindIs "slice" $conf.persistence) }}
{{- $values := merge (dict $key (merge (dict "persistence" $claims) (omit $conf "persistence"))) (omit $.Values $key) }}
{{ include "chart.pvc" (merge (dict "Values" $values) (omit $ctx "Values")) }}
{{- end }}
{{- end }}
{{ include (printf "chart.%s" (lower $kind)) $ctx }}
{{- if $conf.ports }}
{{ include "chart.service" $ctx }}
{{- if and (eq $kind "StatefulSet") (not $conf.serviceName) }}
{{ include "chart.service.headless" $ctx }}
{{- end }}
{{- end }}
{{- if or $conf.pdb (and (default dict $.Values.global).pdb (ne $kind "DaemonSet")) }}
{{ include "chart.pdb" $ctx }}
{{- end }}
{{- range $entrypoint := list "hpa" "vpa" "scaledobject" "ingress" "httproute" "agentgatewaypolicy" "podmonitor" "servicemonitor" }}
{{ include (printf "chart.%s" $entrypoint) $ctx }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}
{{- range $holder, $entrypoint := dict "cronjobs" "chart.cronjob" "jobs" "chart.job" "scaledJobs" "chart.scaledjob" }}
{{- $components := index $.Values $holder }}
{{- range $key, $conf := ternary $components dict (kindIs "map" $components) }}
{{- $conf = default dict $conf }}
{{- if ne (toString $conf.enabled) "false" }}
{{- $ctx := dict "Values" $.Values "Release" $.Release "Chart" $.Chart "Files" $.Files "cmp" $key "omitDisabled" true }}
{{- include "chart.all.requireKey" (dict "ctx" $ctx "path" (printf "%s.%s" $holder $key)) }}
{{- include "networkPolicy.requireName" (dict "path" (printf "%s.%s: " $holder $key) "map" $conf "key" "networkPolicy" "names" (list "networkpolicy" "networkpolicies")) }}
{{- /* Components of the same name share one identity, that of the first (common.component.values). */}}
{{- $identityKeys := list "serviceAccount" "rbac" "rbacCluster" "networkPolicy" }}
{{- $own := dict }}
{{- $read := dict }}
{{- $_ := include "common.componentName" $ctx }}
{{- $source := include "common.component.values" $ctx | fromYaml }}
{{- range $identityKeys }}
{{- if hasKey $conf . }}{{ $_ := set $own . (index $conf .) }}{{- end }}
{{- if hasKey $source . }}{{ $_ := set $read . (index $source .) }}{{- end }}
{{- end }}
{{- if and (ne (toYaml $own | fromYaml | toJson) (toJson $read)) (or $own (not (has $key $identities))) }}
{{- fail (printf "%s.%s: %q is also the name of a component declared before it, and %s are read from there. Rename one of the two" $holder $key $key (join ", " $identityKeys)) }}
{{- end }}
{{- if not (has $key $identities) }}
{{- $identities = append $identities $key }}
{{ include "chart.all.identity" (dict "ctx" $ctx "component" $conf) }}
{{- end }}
{{ include $entrypoint $ctx }}
{{- end }}
{{- end }}
{{- end }}
{{- end -}}

{{/*
Values are read from the "_" form of a key. common.componentName fails when only
the "-" form exists; when another component has the "_" form, this one would
render with the values of that one, or with none.
*/}}
{{- define "chart.all.requireKey" -}}
{{- $key := include "common.cmp.valuesKey" .ctx.cmp -}}
{{- if ne $key .ctx.cmp -}}
{{- $_ := include "common.componentName" .ctx -}}
{{- fail (printf "%s: its values are read from the key %q, which the values also have. Rename one of the two" .path $key) -}}
{{- end -}}
{{- end -}}

{{/*
What a component is and may do: ServiceAccount (when its pod names one), RBAC
and NetworkPolicy.
*/}}
{{- define "chart.all.identity" -}}
{{- if include "common.serviceAccount" (dict "component" .component "root" .ctx "cmp" .ctx.cmp) | trim }}
{{ include "chart.serviceaccount" .ctx }}
{{- end }}
{{ include "chart.rbac.component" .ctx }}
{{ include "chart.networkpolicy.component" .ctx }}
{{- end -}}
