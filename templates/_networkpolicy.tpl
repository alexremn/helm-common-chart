{{/*
=============================================================================
NETWORKPOLICY TEMPLATE
Per-component (selects the component's pods automatically) and top-level
(.Values.networkPolicies map; freeform passthrough).
=============================================================================

DEFAULT: policyTypes = [Ingress], plus Egress when <cmp>.networkPolicy.egress has
rules, as Kubernetes infers it. Without egress rules, egress is unrestricted; to
deny all of it set <cmp>.networkPolicy.policyTypes: [Ingress, Egress].

See tests/smoke/values-networkpolicy-egress.yaml for an example.
*/}}

{{/*
Resolve a NetworkPolicy port. If the value is a string, treat it as a port
*name* and resolve against the component's .ports map (NetworkPolicy ports
must reference container port numbers, not service port names). If numeric,
pass through.
*/}}
{{- define "networkPolicy.port" -}}
{{- $port := .port -}}
{{- $componentValues := .componentValues -}}
{{- if kindIs "string" $port -}}
{{- $resolved := dig "ports" $port nil $componentValues -}}
{{- if not $resolved -}}
  {{- fail (printf "NetworkPolicy port name %q not found in component.ports" $port) -}}
{{- end -}}
{{- /* Same resolution as common.ports. An empty port would allow every port. */ -}}
{{- if kindIs "map" $resolved -}}{{- $resolved = default $resolved.port $resolved.containerPort -}}{{- end -}}
{{- if not $resolved -}}
  {{- fail (printf "NetworkPolicy port name %q: component.ports entry has no container port number (set containerPort or port)" $port) -}}
{{- end -}}
{{ $resolved }}
{{- else -}}
{{ $port }}
{{- end -}}
{{- end -}}

{{/*
Fail on a rule, peer or port without a value, and on a rule whose from, to,
ports or port number has no value: Kubernetes reads each as "allow all". Leave
the key out to allow all on purpose. A rule with any other key fails too: it
lacks its `-` or has a typo, and dropping the key would widen the policy. So
does a policy with a key that is not in `keys`, and one with rules for a
direction that its policyTypes leaves out.
Parameters: path (prefix of the message), policy (map with ingress/egress),
keys (the sorted keys a policy may have)
*/}}
{{- define "networkPolicy.requireItems" -}}
{{- include "networkPolicy.requireKeys" (dict "path" .path "map" .policy "keys" .keys) -}}
{{- if not (or (kindIs "invalid" .policy.policyTypes) (kindIs "slice" .policy.policyTypes)) }}{{- fail (printf "%spolicyTypes must be a list" .path) }}{{- end -}}
{{- range $direction := list "ingress" "egress" -}}
{{- $rules := index $.policy $direction -}}
{{- $peerKey := ternary "from" "to" (eq $direction "ingress") -}}
{{- if not (or (kindIs "invalid" $rules) (kindIs "slice" $rules) (kindIs "map" $rules)) }}{{- fail (printf "%s%s must be a list of rules. To deny all %s, leave it out and %s" $.path $direction $direction (ternary "keep Ingress in policyTypes" "set policyTypes: [Ingress, Egress]" (eq $direction "ingress"))) }}{{- end -}}
{{- include "networkPolicy.requireEntries" (dict "path" (printf "%s%s" $.path $direction) "map" $rules) -}}
{{- if kindIs "map" $rules }}{{- $rules = values $rules }}{{- end -}}
{{- include "common.requireItems" (dict "path" (printf "%s%s" $.path $direction) "list" $rules) -}}
{{- if kindIs "slice" $rules -}}
{{- $allowsAll := false -}}
{{- range $rule := $rules -}}
{{- if not (kindIs "map" $rule) }}{{- fail (printf "%s%s has a rule that is not a map with %s or ports. Check for a missing `-`" $.path $direction $peerKey) }}{{- end -}}
{{- range $key := keys (omit $rule $peerKey "ports") | sortAlpha }}{{- fail (printf "%s%s has a rule with the key %q. It takes only %s and ports: check for a missing `-` or a typo" $.path $direction $key $peerKey) }}{{- end -}}
{{- range $key := list "from" "to" "ports" -}}
{{- if hasKey $rule $key -}}
{{- $path := printf "%s%s %s" $.path $direction $key -}}
{{- $items := index $rule $key -}}
{{- if eq $key "ports" }}{{- include "networkPolicy.requireEntries" (dict "path" $path "map" $items) }}{{- end -}}
{{- /* The component template takes ports as a map too; an empty one allows all. */ -}}
{{- if and (eq $key "ports") (kindIs "map" $items) $items }}{{- $items = values $items }}{{- end -}}
{{- if kindIs "invalid" $items }}{{- fail (printf "%s has no value, which allows all traffic. Fill it in, or leave the key out to allow all" $path) }}{{- end -}}
{{- if not (kindIs "slice" $items) }}{{- fail (printf "%s must be a list" $path) }}{{- end -}}
{{- include "common.requireItems" (dict "path" $path "list" $items) -}}
{{- if ne $key "ports" }}{{- range $peer := $items }}{{- include "networkPolicy.requirePeer" (dict "path" $path "peer" $peer) }}{{- end }}{{- end -}}
{{- end -}}
{{- end -}}
{{- range $port := $rule.ports -}}
{{- if and (kindIs "map" $port) (not (hasKey $port "port")) (or (omit $port "protocol") (and $port (not $port.protocol))) }}{{- fail (printf "%s%s ports has an entry without `port`, which allows every port. Check for a typo" $.path $direction) }}{{- end -}}
{{- if kindIs "map" $port }}{{- range $key := keys (omit $port "port" "protocol" "endPort") | sortAlpha }}{{- fail (printf "%s%s ports has an entry with the key %q. It takes only port, protocol and endPort: check for a typo" $.path $direction $key) }}{{- end }}{{- end -}}
{{- if and (kindIs "map" $port) (hasKey $port "port") (kindIs "invalid" $port.port) }}{{- fail (printf "%s%s port has no value, which allows every port. Fill it in, or leave the key out to allow all" $.path $direction) }}{{- end -}}
{{- end -}}
{{- if not (or (index $rule $peerKey) $rule.ports) }}{{- $allowsAll = true }}{{- end -}}
{{- end -}}
{{- /* A rule that allows all means the same when it is ignored. */ -}}
{{- $types := $.policy.policyTypes -}}
{{- if and $rules $types (kindIs "slice" $types) (not (has (title $direction) $types)) (not $allowsAll) }}{{- fail (printf "%spolicyTypes has no %s, so Kubernetes ignores the %s rules and this policy does not restrict %s. Add %s, or remove the rules" $.path (title $direction) $direction $direction (title $direction)) }}{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
Fail on a key that is not in `keys`.
Parameters: path (prefix of the message), map, keys (sorted, at least two)
*/}}
{{- define "networkPolicy.requireKeys" -}}
{{- if kindIs "map" .map -}}
{{- range $key := keys .map | sortAlpha -}}
{{- if not (has $key $.keys) }}{{- fail (printf "%s%s is not a valid key. Use %s or %s" $.path $key (initial $.keys | join ", ") (last $.keys)) }}{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
Fail on a misspelled networkPolicy or networkPolicies: no policy would render.
Parameters: path (prefix of the message), map, key (the right spelling),
names (lowercase spellings to look for)
*/}}
{{- define "networkPolicy.requireName" -}}
{{- range $key := keys .map | sortAlpha -}}
{{- if and (ne $key $.key) (has (lower $key) $.names) }}{{- fail (printf "%s%s is not a valid key. Use %s" $.path $key $.key) }}{{- end -}}
{{- end -}}
{{- end -}}

{{/*
Fail on a rule or port without a value when they are given as a map.
Parameters: path (prefix of the message), map
*/}}
{{- define "networkPolicy.requireEntries" -}}
{{- if kindIs "map" .map -}}
{{- range $name, $entry := .map -}}
{{- if kindIs "invalid" $entry }}{{- fail (printf "%s.%s has no value. Fill it in or remove it" $.path $name) }}{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
Fail on a key of a selector or peer that is there without a value: the policy
would match more than it says.
Parameters: path (prefix of the message), map, keys
*/}}
{{- define "networkPolicy.requireValues" -}}
{{- if kindIs "map" .map -}}
{{- range $key := .keys -}}
{{- if and (hasKey $.map $key) (kindIs "invalid" (index $.map $key)) }}{{- fail (printf "%s%s has no value, which widens the policy. Fill it in, or leave the key out to mean that" $.path $key) }}{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
Check one from/to entry with networkPolicy.requireKeys and requireValues.
Parameters: path, peer
*/}}
{{- define "networkPolicy.requirePeer" -}}
{{- if kindIs "map" .peer -}}
{{- include "networkPolicy.requireKeys" (dict "path" (printf "%s " .path) "map" .peer "keys" (list "ipBlock" "namespaceSelector" "podSelector")) -}}
{{- include "networkPolicy.requireKeys" (dict "path" (printf "%s ipBlock." .path) "map" .peer.ipBlock "keys" (list "cidr" "except")) -}}
{{- include "networkPolicy.requireValues" (dict "path" (printf "%s " .path) "map" .peer "keys" (list "podSelector")) -}}
{{- range $key := list "podSelector" "namespaceSelector" -}}
{{- include "networkPolicy.requireKeys" (dict "path" (printf "%s %s." $.path $key) "map" (index $.peer $key) "keys" (list "matchExpressions" "matchLabels")) -}}
{{- include "networkPolicy.requireValues" (dict "path" (printf "%s %s." $.path $key) "map" (index $.peer $key) "keys" (list "matchLabels" "matchExpressions")) -}}
{{- end -}}
{{- include "networkPolicy.requireValues" (dict "path" (printf "%s ipBlock." .path) "map" .peer.ipBlock "keys" (list "except")) -}}
{{- end -}}
{{- end -}}

{{/*
Fail when another component of the same name has a networkPolicy: under the same
key only the first component's is read (chart.all checks that itself), and under
another key, such as `Web` next to `web`, both render under one name.
Parameters: root, cmp (the rendered name), policy (the component's own)
*/}}
{{- define "networkPolicy.requireOwnName" -}}
{{- $own := include "common.cmp.valuesKey" .root.cmp -}}
{{- $active := and .policy (ne (dig "enabled" true .policy) false) -}}
{{- range $holder := list "" "cronjobs" "jobs" "scaledJobs" -}}
{{- $components := ternary $.root.Values (index $.root.Values $holder) (eq $holder "") -}}
{{- range $key, $conf := ternary $components dict (kindIs "map" $components) -}}
{{- if and (kindIs "map" $conf) (ne (toString $conf.enabled) "false") -}}
{{- /* A top-level map can be the values of a subchart: `my-app` is never read as a component, and chart.all needs a workloadKind. */ -}}
{{- $isComponent := or $holder $conf.workloadKind (not (or $.root.omitDisabled (contains "-" $key))) -}}
{{- $other := $conf.networkPolicy -}}
{{- if and $isComponent (kindIs "map" $other) $other (eq (include "common.componentName" (dict "cmp" $key)) $.cmp) -}}
{{- $clash := and $active (ne $key $own) -}}
{{- if and (eq (include "common.cmp.valuesKey" $key) $own) (not $.root.omitDisabled) }}{{- $clash = ne (toYaml $other | fromYaml | toJson) (toJson $.policy) }}{{- end -}}
{{- if and $clash (ne (dig "enabled" true $other) false) }}{{- fail (printf "component '%s': the networkPolicy of %s would be ignored or replaced, because another component has the same name. Rename one of the two" $.cmp (list $holder $key | compact | join ".")) }}{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- define "chart.networkpolicy" }}
{{- include "chart.networkpolicy.component" . }}
{{- include "chart.networkpolicy.shared" . }}
{{- end }}

{{/* The component's own NetworkPolicy. */}}
{{- define "chart.networkpolicy.component" }}
{{- $svc := include "common.appName" . | trim }}
{{- $cmp := include "common.componentName" . | trim }}
{{- $env := include "common.environment" . | trim }}
{{- $componentValues := include "common.component.values" . | fromYaml }}
{{- include "networkPolicy.requireName" (dict "path" (printf "component '%s': " $cmp) "map" $componentValues "key" "networkPolicy" "names" (list "networkpolicy" "networkpolicies")) }}
{{- $np := $componentValues.networkPolicy | default dict }}
{{- $labelCtx := dict "svc" $svc "cmp" $cmp "env" $env "Values" .Values "Release" .Release "Chart" .Chart }}

{{- include "networkPolicy.requireOwnName" (dict "root" . "cmp" $cmp "policy" $np) }}

{{- /* Per-component NetworkPolicy. */ -}}
{{- if and $np (ne (dig "enabled" true $np) false) }}
{{- include "networkPolicy.requireItems" (dict "path" (printf "component '%s': networkPolicy." $cmp) "policy" $np "keys" (list "annotations" "egress" "enabled" "ingress" "policyTypes")) }}
{{- if and (kindIs "map" .Values.networkPolicies) (not (kindIs "invalid" (index .Values.networkPolicies $cmp))) }}
{{- fail (printf "component '%s': networkPolicies.%s has the same name as the component's own policy, so one would replace the other. Rename the entry" $cmp $cmp) }}
{{- end }}
{{- $podLabels := include "common.labels.pod" $labelCtx | fromYaml }}
{{- range $key, $value := include "common.labels.matchLabels" $labelCtx | fromYaml }}
{{- if ne $value (index $podLabels $key) }}{{- fail (printf "component '%s': the pods do not carry the label %s with the value its networkPolicy selects, so the policy would match none of them. Check global.extraLabels: leave the label out there, or on a new install set it in global.selectorLabels" $cmp $key) }}{{- end }}
{{- end }}
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: {{ $cmp }}
  labels:
    {{- include "common.labels" $labelCtx | nindent 4 }}
  {{- $npCompAnn := include "common.metadata.annotations" (dict "root" $ "annotations" (dig "annotations" dict $np)) | trim }}
  {{- if $npCompAnn }}
  annotations:
    {{- $npCompAnn | nindent 4 }}
  {{- end }}
spec:
  podSelector:
    matchLabels:
      {{- include "common.labels.matchLabels" $labelCtx | nindent 6 }}
  policyTypes: {{ default (ternary (list "Ingress" "Egress") (list "Ingress") (not (empty $np.egress))) $np.policyTypes | toYaml | nindent 4 }}
  {{- with $np.ingress }}
  ingress:
  {{- range $rule := . }}
    - {{- if not (or $rule.from $rule.ports) }} {}{{- end }}
      {{- if $rule.from }}
      from: {{ toYaml $rule.from | nindent 8 }}
      {{- end }}
      {{- if $rule.ports }}
      ports:
      {{- range $port := $rule.ports }}
        - protocol: {{ default "TCP" $port.protocol }}
          port: {{ include "networkPolicy.port" (dict "port" $port.port "componentValues" $componentValues) }}
          {{- with $port.endPort }}
          endPort: {{ . }}
          {{- end }}
      {{- end }}
      {{- end }}
  {{- end }}
  {{- end }}
  {{- with $np.egress }}
  egress:
  {{- range $rule := . }}
    - {{- if not (or $rule.to $rule.ports) }} {}{{- end }}
      {{- if $rule.to }}
      to: {{ toYaml $rule.to | nindent 8 }}
      {{- end }}
      {{- if $rule.ports }}
      ports:
      {{- range $port := $rule.ports }}
        - protocol: {{ default "TCP" $port.protocol }}
          port: {{ include "networkPolicy.port" (dict "port" $port.port "componentValues" $componentValues) }}
          {{- with $port.endPort }}
          endPort: {{ . }}
          {{- end }}
      {{- end }}
      {{- end }}
  {{- end }}
  {{- end }}
{{- end }}

{{- end }}

{{/*
Top-level networkPolicies map: freeform spec passthrough. Object name is the
verbatim consumer key; build a component-free label ctx so these shared
resources are not stamped with a component they don't own.
*/}}
{{- define "chart.networkpolicy.shared" }}
{{- $svc := include "common.appName" . | trim }}
{{- $env := include "common.environment" . | trim }}
{{- $values := omit (default dict .Values) -}}
{{- $topLabelCtx := dict "svc" $svc "cmp" "" "env" $env "Values" .Values "Release" .Release "Chart" .Chart -}}
{{- include "networkPolicy.requireName" (dict "path" "" "map" $values "key" "networkPolicies" "names" (list "networkpolicies")) }}
{{- range $name, $spec := dig "networkPolicies" dict $values }}
{{- if kindIs "invalid" $spec }}{{ continue }}{{- end }}
{{- if not (kindIs "map" $spec) }}{{- fail (printf "networkPolicies.%s must be a map. Each entry is a policy under its name" $name) }}{{- end }}
{{- include "networkPolicy.requireItems" (dict "path" (printf "networkPolicies.%s: " $name) "policy" $spec "keys" (list "annotations" "egress" "ingress" "labels" "podSelector" "policyTypes")) }}
{{- include "networkPolicy.requireValues" (dict "path" (printf "networkPolicies.%s: " $name) "map" $spec "keys" (list "podSelector")) }}
{{- include "networkPolicy.requireKeys" (dict "path" (printf "networkPolicies.%s: podSelector." $name) "map" $spec.podSelector "keys" (list "matchExpressions" "matchLabels")) }}
{{- include "networkPolicy.requireValues" (dict "path" (printf "networkPolicies.%s: podSelector." $name) "map" $spec.podSelector "keys" (list "matchLabels" "matchExpressions")) }}
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: {{ $name }}
  labels:
    {{- include "common.labels" (merge (dict "extraLabels" (default dict $spec.labels)) $topLabelCtx) | nindent 4 }}
  {{- /* `annotations` and `labels` are metadata, not spec: emitting them
         verbatim inside `spec:` produces a manifest the API server rejects. */ -}}
  {{- $npAnn := include "common.metadata.annotations" (dict "root" $ "annotations" (dig "annotations" dict $spec)) | trim }}
  {{- if $npAnn }}
  annotations:
    {{- $npAnn | nindent 4 }}
  {{- end }}
spec:{{ toYaml (omit $spec "annotations" "labels") | nindent 2 }}
{{- end }}
{{- end }}
