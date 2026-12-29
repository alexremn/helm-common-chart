{{/*
The `triggers` list of a ScaledObject or ScaledJob, from `<component>.scaling.triggers`.

A trigger is written flat or as KEDA has it: every key that is not a field of
the trigger itself becomes KEDA metadata, and `metadata` is layered on top, so
any scaler option works without this chart knowing it. KEDA types metadata as
map[string]string, hence every value is stringified. On top of that:

  cron        `stop` is an alias of `end`; timezone defaults to Etc/UTC
  prometheus  serverAddress defaults to global.prometheusEndpoint; query is tpl'd
  redis       hostEnv / usernameEnv / passwordEnv are aliases of the *FromEnv
              keys, which default to REDIS_*; enableTLS defaults to true

Parameters: root, component
*/}}
{{- define "common.keda.triggers" -}}
{{- $root := .root -}}
{{- $component := .component -}}
{{- range $trigger := $component.scaling.triggers -}}
{{- $type := required "scaling.triggers[]: type is required" $trigger.type -}}
{{- $raw := omit $trigger "type" "metadata" "authenticationRef" "name" "metricType" "useCachedMetrics" "extraConfig" -}}
{{- $aliases := dict -}}
{{- if eq $type "cron" }}{{- $aliases = dict "stop" "end" }}{{- end -}}
{{- if eq $type "redis" }}{{- $aliases = dict "hostEnv" "addressFromEnv" "usernameEnv" "usernameFromEnv" "passwordEnv" "passwordFromEnv" }}{{- end -}}
{{- $meta := dict -}}
{{- range $layer := list $raw (default dict $trigger.metadata) -}}
{{- range $key, $value := $layer -}}
{{- if not (or (kindIs "invalid" $value) (and (eq (toString $value) "") (hasKey $raw $key))) }}{{- $_ := set $meta (default $key (index $aliases $key)) (include "common.toString" $value) }}{{- end -}}
{{- end -}}
{{- end -}}
{{- if eq $type "cron" -}}
{{- $meta = merge $meta (dict "timezone" "Etc/UTC") -}}
{{- range $key := list "start" "end" }}{{- $_ := required (printf "scaling trigger cron requires `%s`" $key) (index $meta $key) }}{{- end -}}
{{- else if eq $type "prometheus" -}}
{{- $address := $meta.serverAddress | default (dig "global" "prometheusEndpoint" "" (omit $root.Values)) -}}
{{- $_ := set $meta "serverAddress" (required "scaling.triggers[].type=prometheus requires serverAddress on the trigger, or global.prometheusEndpoint, to be set" (toString $address)) -}}
{{- /* F2: scope tpl context to Values/Release/Chart + componentValues
       instead of leaking the full chart root. */ -}}
{{- if and $meta.query (eq (include "common.tpl.enabled" (dict "root" $root "component" $component)) "true") -}}
{{- $_ := set $meta "query" (tpl $meta.query (dict "Values" $root.Values "Release" $root.Release "Chart" $root.Chart "componentValues" $component)) -}}
{{- end -}}
{{- else if eq $type "redis" -}}
{{- if not (or $meta.address $meta.host $meta.hostFromEnv) }}{{- $meta = merge $meta (dict "addressFromEnv" "REDIS_HOST") }}{{- end -}}
{{- $meta = merge $meta (dict "enableTLS" "true" "usernameFromEnv" "REDIS_USERNAME" "passwordFromEnv" "REDIS_PASSWORD") -}}
{{- end }}
- type: {{ $type }}
  metadata: {{ toYaml $meta | nindent 4 }}
  {{- range $key := list "authenticationRef" "name" "metricType" "useCachedMetrics" }}
  {{- if not (has (index $trigger $key) (list nil "")) }}
  {{- toYaml (dict $key (index $trigger $key)) | nindent 2 }}
  {{- end }}
  {{- end }}
  {{- with $trigger.extraConfig }}
  {{- toYaml . | nindent 2 }}
  {{- end }}
{{- end -}}
{{- end -}}
