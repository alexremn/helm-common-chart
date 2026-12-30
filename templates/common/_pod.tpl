{{/*
=============================================================================
POD CONFIGURATION HELPERS
=============================================================================
*/}}

{{/*
Add node selector to pods if specified
Usage: {{ include "common.nodeSelector" .Values.myComponent }}
*/}}
{{- define "common.nodeSelector" }}
{{- include "common.passthroughField" (dict "src" . "key" "nodeSelector") }}
{{- end }}

{{/*
Add image pull secrets to pods.

Accepts two calling conventions for backward compatibility:
  1. Legacy: passes a component map directly. Looks at `.imagePullSecrets`.
  2. New:    passes `(dict "component" <map> "root" $)`. Looks at the
             component first, then falls back to `.Values.global.imagePullSecrets`.

Either form supports `imagePullSecrets` as a string, a slice of strings/maps,
or a single map with a `name` field.

Usage: {{ include "common.imagePullSecrets" (dict "component" .Values.web "root" $) }}
       {{ include "common.imagePullSecrets" .Values.web }}    {{/* legacy */}}
*/}}
{{- define "common.imagePullSecrets" -}}
{{- $component := dict -}}
{{- $globalSecrets := "" -}}
{{- $hasGlobal := false -}}
{{- if and (kindIs "map" .) (hasKey . "component") (hasKey . "root") -}}
  {{- $component = default dict .component -}}
  {{- $values := omit (default dict (default dict .root).Values) -}}
  {{- $g := dig "global" "imagePullSecrets" "" $values -}}
  {{- if not (kindIs "invalid" $g) -}}
    {{- if not (eq (printf "%v" $g) "") -}}
      {{- $globalSecrets = $g -}}
      {{- $hasGlobal = true -}}
    {{- end -}}
  {{- end -}}
{{- else if kindIs "map" . -}}
  {{- $component = . -}}
{{- end -}}
{{- $secrets := "" -}}
{{- $hasSecrets := false -}}
{{- if and (kindIs "map" $component) (hasKey $component "imagePullSecrets") -}}
  {{- $secrets = $component.imagePullSecrets -}}
  {{- $hasSecrets = true -}}
{{- else if $hasGlobal -}}
  {{- $secrets = $globalSecrets -}}
  {{- $hasSecrets = true -}}
{{- end -}}
{{- if $hasSecrets }}
imagePullSecrets:
{{- if kindIs "string" $secrets }}
  - name: {{ $secrets }}
{{- else if kindIs "slice" $secrets }}
  {{- include "common.imagePullSecrets.list" $secrets | nindent 2 }}
{{- else if kindIs "map" $secrets }}
  - name: {{ $secrets.name }}
{{- end }}
{{- end }}
{{- end }}

{{/*
A list of pull secrets as Kubernetes object references: a plain name becomes
{name: <name>}. Shared by the pod spec and the ServiceAccount.
Usage: {{ include "common.imagePullSecrets.list" (list "regcred" (dict "name" "other")) }}
*/}}
{{- define "common.imagePullSecrets.list" -}}
{{- $refs := list -}}
{{- range . -}}
{{- $refs = append $refs (ternary (dict "name" .) . (kindIs "string" .)) -}}
{{- end -}}
{{- toYaml $refs -}}
{{- end -}}

{{/*
Add topology spread constraints to pods if specified. A constraint without a
labelSelector counts no pods and spreads nothing, so with `matchLabels` (the
component's selector labels, as YAML) it gets those.
Usage: {{ include "common.topologySpreadConstraints" (dict "component" .Values.web "matchLabels" (include "common.labels.matchLabels" $labelCtx)) }}
       {{ include "common.topologySpreadConstraints" .Values.web }}    {{/* legacy: as written */}}
*/}}
{{- define "common.topologySpreadConstraints" }}
{{- if and (kindIs "map" .) (hasKey . "component") (hasKey . "matchLabels") }}
{{- $matchLabels := .matchLabels }}
{{- with (default dict .component).topologySpreadConstraints }}
{{- $constraints := list }}
{{- range $constraint := . }}
{{- if not (hasKey $constraint "labelSelector") }}
{{- $constraint = merge (dict "labelSelector" (dict "matchLabels" (fromYaml $matchLabels))) $constraint }}
{{- end }}
{{- $constraints = append $constraints $constraint }}
{{- end }}
{{- include "common.passthroughField" (dict "src" (dict "topologySpreadConstraints" $constraints) "key" "topologySpreadConstraints") }}
{{- end }}
{{- else }}
{{- include "common.passthroughField" (dict "src" . "key" "topologySpreadConstraints") }}
{{- end }}
{{- end }}

{{/*
Configure the priority class name for a pod
Usage: {{ include "common.priorityClassName" .Values.myComponent }}
*/}}
{{- define "common.priorityClassName" }}
{{- include "common.passthroughField" (dict "src" . "key" "priorityClassName" "scalar" true) }}
{{- end }}

{{/*
Configure host aliases for a pod
Usage: {{ include "common.hostAliases" .Values.myComponent }}
*/}}
{{- define "common.hostAliases" }}
{{- include "common.passthroughField" (dict "src" . "key" "hostAliases") }}
{{- end }}

{{/*
Configure pod annotations.

Returns ONLY the YAML body of the annotations map (no leading `annotations:` key).
The caller is responsible for emitting the `annotations:` line itself, gated on
the helper output being non-empty. This avoids doubled `annotations:` blocks
when a caller (which also needs to indent the output) wraps the include site.

Usage:
  {{- $podAnn := include "common.podAnnotations" .Values.myComponent | trim }}
  {{- if $podAnn }}
  annotations:
    {{- $podAnn | nindent 4 }}
  {{- end }}
*/}}
{{- define "common.podAnnotations" -}}
{{- if kindIs "map" . -}}
{{- if hasKey . "podAnnotations" -}}
{{- include "common.annotations" (dict "annotations" .podAnnotations) }}
{{- end }}
{{- end }}
{{- end -}}

{{/*
checksum/config rollout annotation.

Returns a sha256 of the component's rendered config sources (ConfigMap, binary
ConfigMap, and native Secret) so a `helm upgrade` that changes config content
also changes the pod template, triggering a rollout — without this, an updated
ConfigMap/Secret leaves running pods on stale config until something else rolls
them. Opt-in only: returns empty unless `<cmp>.rollOnConfigChange: true` or
`global.checksumAnnotations: true`, so default golden output is unchanged.

The hash is computed over in-chart rendered manifests (deterministic, offline).

Usage:
  {{ include "common.configChecksum" (dict "root" $ "component" $componentValues "cmp" $cmp) }}
*/}}
{{- define "common.configChecksum" -}}
{{- $root := .root -}}
{{- $component := default dict .component -}}
{{- $cmp := .cmp -}}
{{- $values := omit (default dict (default dict $root).Values) -}}
{{- /* Under ArgoCD there is no `helm upgrade` event, so this hash is the only
       config-driven rollout mechanism — default it on there. */ -}}
{{- $checksumDefault := eq (include "common.deployTool" $root) "argocd" -}}
{{- $optIn := or (dig "rollOnConfigChange" false $component) (dig "global" "checksumAnnotations" $checksumDefault $values) -}}
{{- if $optIn -}}
{{- $ctx := dict "Values" $root.Values "Release" $root.Release "Chart" $root.Chart "Files" $root.Files "cmp" $cmp -}}
{{- $cm := include "chart.configmap" $ctx -}}
{{- $bcm := include "chart.binaryconfigmap" $ctx -}}
{{- $sec := "" -}}
{{- if hasKey $values "nativeSecrets" -}}{{- $sec = include "chart.secret" $ctx -}}{{- end -}}
{{- printf "%s\n%s\n%s" $cm $bcm $sec | sha256sum -}}
{{- end -}}
{{- end -}}

{{/*
Merge the chart-computed `checksum/config` rollout annotation with the
consumer's `podAnnotations` into ONE map before emitting.

Deployment/StatefulSet/DaemonSet used to emit these as two concatenated
annotation blocks; a consumer setting `podAnnotations.checksum/config`
produced a duplicate `checksum/config` mapping key -- accepted by Go's
lenient YAML but rejected by `kubeconform -strict` (and by ArgoCD's own
recommended server-side apply).

Precedence: the consumer's `podAnnotations` wins on collision -- a consumer
who explicitly sets `checksum/config` is overriding the chart's automatic
rollout hash deliberately. This mirrors the precedence
`common.metadata.annotations` already established between a chart-emitted
default and a resource's own annotations; `checksum/config` here plays the
same role as that helper's `defaults` parameter.

Returns the full `annotations:` block (or nothing, if both inputs are
empty) at the fixed indent used by all three call sites (`template.metadata`).

Parameters:
  configChecksum — the (trimmed) output of common.configChecksum, or ""
  podAnnotations — the (trimmed) YAML body from common.podAnnotations, or ""

Usage:
  {{- $podAnn := include "common.podAnnotations" $componentValues | trim }}
  {{- $configChecksum := include "common.configChecksum" (dict "root" $ "component" $componentValues "cmp" $cmp) | trim }}
  {{- include "common.podTemplate.annotations" (dict "configChecksum" $configChecksum "podAnnotations" $podAnn) }}
*/}}
{{- define "common.podTemplate.annotations" -}}
{{- $merged := dict -}}
{{- with .configChecksum -}}
  {{- $_ := set $merged "checksum/config" . -}}
{{- end -}}
{{- with .podAnnotations -}}
  {{- range $key, $val := fromYaml . -}}
    {{- $_ := set $merged $key $val -}}
  {{- end -}}
{{- end -}}
{{- if gt (len $merged) 0 }}
      annotations:
        {{- toYaml $merged | nindent 8 }}
{{- end -}}
{{- end -}}

{{/*
Render a list of container specs (init containers or sidecars), injecting the
posture-derived container securityContext into each, with the container's own
`securityContext` winning (deep-merged). Accepts the map form (name -> spec) or
the slice form (list of specs carrying their own `name`). Emits list items at
column 0 with bodies at +2; the caller positions them.

Parameters: containers (map|slice), sec (merged posture container secCtx map)
*/}}
{{- define "common.renderContainers" -}}
{{- $containers := .containers -}}
{{- $sec := default dict .sec -}}
{{- if kindIs "map" $containers }}
{{- range $name, $c := $containers }}
{{- if kindIs "invalid" $c }}{{ continue }}{{- end }}
- name: {{ $name }}
  {{- $own := deepCopy (default dict $c.securityContext) }}
  {{- include "common._securityContext.pruneCapabilities" $own }}
  {{- $merged := mergeOverwrite (deepCopy $sec) $own }}
  {{- with omit $c "securityContext" }}
  {{- toYaml . | nindent 2 }}
  {{- end }}
  {{- if gt (len $merged) 0 }}
  securityContext:
    {{- toYaml $merged | nindent 4 }}
  {{- end }}
{{- end }}
{{- else if kindIs "slice" $containers }}
{{- range $c := $containers }}
- name: {{ required "container entry requires a name" $c.name }}
  {{- $own := deepCopy (default dict $c.securityContext) }}
  {{- include "common._securityContext.pruneCapabilities" $own }}
  {{- $merged := mergeOverwrite (deepCopy $sec) $own }}
  {{- with omit $c "name" "securityContext" }}
  {{- toYaml . | nindent 2 }}
  {{- end }}
  {{- if gt (len $merged) 0 }}
  securityContext:
    {{- toYaml $merged | nindent 4 }}
  {{- end }}
{{- end }}
{{- end }}
{{- end -}}

{{/*
Resolve the container securityContext init containers and sidecars start from:
posture and global defaults, plus what the component sets for its main
container, except the privileges. A sidecar does not become privileged because
the app is; it asks for that in its own `securityContext`. The user, group and
filesystem settings are inherited as they are, and so is `windowsOptions`, whose
hostProcess has to be the same in the whole pod. Empty when no root context is
available (legacy bare-map callers get no injection).
*/}}
{{- define "common.auxContainers.secCtx" -}}
{{- $root := default dict .root -}}
{{- $component := default dict .component -}}
{{- if $root -}}
{{- $own := dict -}}
{{- if kindIs "map" $component.securityContext -}}
{{- if kindIs "map" $component.securityContext.container }}{{- $own = $component.securityContext.container }}{{- end -}}
{{- end -}}
{{- $inherited := omit $own "privileged" "allowPrivilegeEscalation" "capabilities" "procMount" -}}
{{- /* The restricting values of those keys are still inherited. */ -}}
{{- range $key := list "privileged" "allowPrivilegeEscalation" -}}
{{- if eq (index $own $key | toString | lower) "false" }}{{- $_ := set $inherited $key false }}{{- end -}}
{{- end -}}
{{- if eq (toString $own.procMount) "Default" }}{{- $_ := set $inherited "procMount" "Default" }}{{- end -}}
{{- range $key := list "seccompProfile" "appArmorProfile" -}}
{{- if contains "type:Unconfined" (toString (index $own $key)) }}{{- $_ := unset $inherited $key }}{{- end -}}
{{- end -}}
{{- if regexMatch "type:(spc_t|unconfined)" (toString $own.seLinuxOptions) }}{{- $_ := set $inherited "seLinuxOptions" (pick $own.seLinuxOptions "level") }}{{- end -}}
{{- if kindIs "map" $own.capabilities -}}
{{- /* An added capability is kept only if the defaults grant it as well. */ -}}
{{- $defaults := (include "common._securityContext.merge" (dict "scope" "container" "root" $root "input" dict "wrapped" true) | fromYaml).capabilities | default dict -}}
{{- $capabilities := pick $own.capabilities "drop" -}}
{{- if and $defaults.add (hasKey $own.capabilities "add") -}}
{{- $add := list -}}
{{- range $capability := $own.capabilities.add }}{{- if has $capability $defaults.add }}{{- $add = append $add $capability }}{{- end }}{{- end -}}
{{- $_ := set $capabilities "add" $add -}}
{{- end -}}
{{- $_ := set $inherited "capabilities" $capabilities -}}
{{- end -}}
{{- include "common._securityContext.merge" (dict "scope" "container" "root" $root "component" (dict "securityContext" (dict "container" $inherited)) "input" dict "wrapped" true) -}}
{{- end -}}
{{- end -}}

{{/*
Configure init containers.

Each init container inherits the container securityContext (so they are hardened
like the main container) but none of the privileges granted to the main
container, while keeping the init container's own `securityContext` as the override — set
`securityContext: {runAsNonRoot: false, readOnlyRootFilesystem: false}` on an
init container that legitimately needs root / a writable rootfs (volume chown,
migrations).

Usage:
  {{ include "common.initContainers" (dict "component" .Values.web "root" $) }}
  {{ include "common.initContainers" .Values.web }}   {{/* legacy: no hardening */}}
*/}}
{{- define "common.initContainers" }}
{{- $component := . }}
{{- $root := dict }}
{{- if and (kindIs "map" .) (hasKey . "component") (hasKey . "root") }}
  {{- $component = default dict .component }}
  {{- $root = default dict .root }}
{{- end }}
{{- if and (kindIs "map" $component) (hasKey $component "initContainers") }}
{{- $sec := include "common.auxContainers.secCtx" (dict "root" $root "component" $component) | fromYaml | default dict }}
initContainers:
{{ include "common.renderContainers" (dict "containers" $component.initContainers "sec" $sec) | trim | indent 2 }}
{{- end }}
{{- end }}

{{/*
Configure long-running sidecar containers, appended to the pod's `containers`
list after the main container. Same securityContext inheritance + per-container
override as init containers; shares the pod's volumes surface.

Map form (name -> spec) or slice form (list with `name`). The main container is
always emitted first by common.workload.podSpec, so the app container is never
dropped — unlike a raw `extraPodConfig.containers`, which is rejected.

Usage: {{ include "common.extraContainers" (dict "component" .Values.web "root" $) }}
*/}}
{{- define "common.extraContainers" }}
{{- $component := . }}
{{- $root := dict }}
{{- if and (kindIs "map" .) (hasKey . "component") (hasKey . "root") }}
  {{- $component = default dict .component }}
  {{- $root = default dict .root }}
{{- end }}
{{- if and (kindIs "map" $component) (hasKey $component "sidecars") }}
{{- $sec := include "common.auxContainers.secCtx" (dict "root" $root "component" $component) | fromYaml | default dict }}
{{- include "common.renderContainers" (dict "containers" $component.sidecars "sec" $sec) }}
{{- end }}
{{- end }}


{{/*
Set up service account for pods.

Accepts either a plain component map (legacy) or
(dict "component" <map> "root" $ "cmp" "<component-name>"). With root,
the rails profile emits a `serviceAccountName` line so the pod stays
bound to the chart's RBAC (resolved through `common.serviceAccountName`);
other profiles omit the line and let Kubernetes apply its own default,
unless the component sets `serviceAccount` or declares RBAC rules, which are
bound to that ServiceAccount.

Only pins a `serviceAccountName` the cluster will actually have:
`chart.serviceAccount` creates the SA unless `serviceAccount.enabled: false`
or `serviceAccount.create: false`. When the SA is not created, the line is
emitted only if the operator supplied an explicit `serviceAccount.name`
(an externally-managed SA); otherwise it is omitted so the pod falls back
to the namespace `default` SA instead of a dangling reference.
*/}}
{{- define "common.serviceAccount" }}
{{- $component := dict -}}
{{- $cmp := "" -}}
{{- $emitDefault := true -}}
{{- if and (kindIs "map" .) (hasKey . "component") (hasKey . "root") -}}
  {{- $component = default dict .component -}}
  {{- $cmp = default "" .cmp -}}
  {{- $profile := include "common.profile" (dict "root" .root "component" $component) -}}
  {{- if ne $profile "rails" -}}
    {{- $emitDefault = false -}}
  {{- end -}}
{{- else if kindIs "map" . -}}
  {{- $component = . -}}
{{- end -}}
{{- $hasSA := and (kindIs "map" $component) (kindIs "map" $component.serviceAccount) -}}
{{- if and (or $hasSA $emitDefault (include "common.rbac.declared" $component)) (include "common.serviceAccount.exists" $component) }}
serviceAccountName: {{ include "common.serviceAccountName" (dict "component" $component "fallback" (default "default" $cmp)) }}
{{- end }}
{{- end }}

{{/*
Standard tolerations from component config.
Usage: {{ include "common.tolerations" . }}
       {{ include "common.tolerations" (dict "component" .Values.web "root" $) }}
*/}}
{{- define "common.tolerations" -}}
{{- $component := dict -}}
{{- $profile := "generic" -}}
{{- if and (kindIs "map" .) (hasKey . "component") (hasKey . "root") -}}
  {{- $component = default dict .component -}}
  {{- $profile = include "common.profile" (dict "root" .root "component" $component) -}}
{{- else if kindIs "map" . -}}
  {{- $component = . -}}
{{- end -}}
{{- if and (kindIs "map" $component) $component.tolerations }}
{{- if ne $profile "rails" }}
tolerations:
{{- toYaml $component.tolerations | nindent 2 }}
{{- else }}
{{/*
Tolerations contract (rails profile):
  - operator: Exists  -> emits operator: Exists, no value:
  - operator: Equal (or unset, k8s default) -> requires explicit `value`;
    fails loudly if missing. No implicit string default.
*/}}
tolerations:
{{- range $component.tolerations }}
{{- $operator := default "Equal" .operator | toString }}
  - {{- if and (eq $operator "Exists") (not .key) }}
    {{- /* Exists without a key matches all keys; no key emitted */ -}}
    {{- else }}
    key: {{ required "Toleration key is required (or use operator: Exists)" .key | toString | quote }}
    {{- end }}
    operator: {{ $operator | quote }}
    {{- if ne $operator "Exists" }}
    {{- if not (hasKey . "value") }}
    {{- fail (printf "toleration with operator=%s requires a value for key %q" $operator (default "" .key | toString)) }}
    {{- end }}
    value: {{ .value | toString | quote }}
    {{- end }}
    effect: {{ default "NoSchedule" .effect | toString | quote }}
    {{- /* 0 means evict immediately; `with` dropped it, which tolerates forever. */}}
    {{- if not (kindIs "invalid" .tolerationSeconds) }}
    tolerationSeconds: {{ .tolerationSeconds }}
    {{- end }}
{{- end }}
{{- end }}
{{- end }}
{{- end -}}

{{/*
Pod-level networking and runtime knobs. Emits only fields that are set.

Strings use `with` so an empty / unset value is skipped. Booleans use
`if hasKey` so an explicit `false` is preserved — `with` treats `false`
as empty and would silently drop a deliberate disable.

Usage: {{ include "common.podRuntime" .Values.myComponent }}
*/}}
{{- define "common.podRuntime" }}
{{- if kindIs "map" . }}
{{- with .dnsPolicy }}
dnsPolicy: {{ . }}
{{- end }}
{{- with .dnsConfig }}
dnsConfig: {{ toYaml . | nindent 2 }}
{{- end }}
{{- with .runtimeClassName }}
runtimeClassName: {{ . }}
{{- end }}
{{- with .schedulerName }}
schedulerName: {{ . }}
{{- end }}
{{- if hasKey . "enableServiceLinks" }}
enableServiceLinks: {{ .enableServiceLinks }}
{{- end }}
{{- if hasKey . "shareProcessNamespace" }}
shareProcessNamespace: {{ .shareProcessNamespace }}
{{- end }}
{{- /* Token automount is governed by the single knob `serviceAccount.automount`
       (default false, secure-by-default). Emitted unconditionally on the pod so
       it is effective whether the pod uses the chart's ServiceAccount or the
       namespace `default` SA — the pod-level field always overrides the SA
       object's setting. The same knob drives the ServiceAccount object in
       _service_account.tpl, so both objects stay in sync. */}}
{{- $sa := dig "serviceAccount" dict . }}
{{- $saAutomount := false }}
{{- if kindIs "map" $sa }}{{ $saAutomount = dig "automount" false $sa }}{{- end }}
automountServiceAccountToken: {{ $saAutomount }}
{{- if hasKey . "hostNetwork" }}
hostNetwork: {{ .hostNetwork }}
{{- end }}
{{- if hasKey . "hostPID" }}
hostPID: {{ .hostPID }}
{{- end }}
{{- if hasKey . "hostIPC" }}
hostIPC: {{ .hostIPC }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Combined affinity helper that includes both node and pod affinities
Usage: {{ include "common.affinity" . }}
*/}}
{{- define "common.affinity" -}}
{{- $svc := .svc -}}
{{- $cmp := .cmp -}}
{{- $env := .env -}}
{{- $val := .val -}}
{{- $rootValues := dict -}}
{{- with .root }}{{- $rootValues = .Values -}}{{- end -}}
{{- if kindIs "map" $val -}}
{{- with $val.affinity -}}
{{- if not (kindIs "map" .) -}}
{{- fail (printf "common.affinity: component '%s' .affinity must be a map, got %s" $cmp (kindOf .)) -}}
{{- end -}}
{{- $nodeAffinity := get . "nodeAffinity" -}}
{{- $podAntiAffinity := get . "podAntiAffinity" -}}
{{- $isLegacyNodeAffinity := kindIs "slice" $nodeAffinity -}}
{{- $isLegacyPodAntiAffinity := and (kindIs "map" $podAntiAffinity) (or (hasKey $podAntiAffinity "default") (hasKey $podAntiAffinity "custom")) -}}
{{- if not (or $isLegacyNodeAffinity $isLegacyPodAntiAffinity) }}
affinity:
{{- toYaml . | nindent 2 }}
{{- else }}
affinity:
{{- with $nodeAffinity }}
{{- if kindIs "slice" . }}
{{- include "common.affinities.legacy.nodeSlice" . | trim | nindent 2 }}
{{- else }}
  nodeAffinity:
{{- toYaml . | nindent 4 }}
{{- end }}
{{- end }}
{{- if and (hasKey . "podAffinity") (not (empty .podAffinity)) }}
  podAffinity:
{{- toYaml .podAffinity | nindent 4 }}
{{- end }}
{{- with $podAntiAffinity }}
{{- if $isLegacyPodAntiAffinity }}
{{- include "common.affinities.legacy.podAntiAffinity" (dict "svc" $svc "cmp" $cmp "env" $env "val" . "Values" $rootValues) | trim | nindent 2 }}
{{- else }}
  podAntiAffinity:
{{- toYaml . | nindent 4 }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}
{{- end -}}

{{/*
Pod security context that can be applied to all pods.
Rails profile keeps legacy defaults; other profiles render only values.
Usage:
- Simple: {{ include "common.pod.securityContext" . }}
- With overrides: {{ include "common.pod.securityContext" (dict "runAsUser" 1000 "runAsGroup" 3000) }}
*/}}
{{- define "common.pod.securityContext" -}}
{{- $input := default dict . -}}
{{- $component := $input -}}
{{- $root := $input -}}
{{- $wrapped := false -}}
{{- if and (kindIs "map" $input) (hasKey $input "component") -}}
  {{- $component = default dict $input.component -}}
  {{- $root = default dict $input.root -}}
  {{- $wrapped = true -}}
{{- end -}}
{{- $secCtx := include "common._securityContext.merge" (dict
    "scope" "pod"
    "root" $root
    "component" $component
    "input" $input
    "wrapped" $wrapped
    "overrideKeys" (list "runAsUser" "runAsGroup" "runAsNonRoot" "fsGroup" "seccompType" "seccompProfile" "fsGroupChangePolicy" "supplementalGroups" "sysctls")) | fromYaml | default dict -}}
{{- if gt (len $secCtx) 0 }}
securityContext:
  {{- if hasKey $secCtx "runAsNonRoot" }}
  runAsNonRoot: {{ $secCtx.runAsNonRoot }}
  {{- end }}
  {{- if hasKey $secCtx "runAsUser" }}
  runAsUser: {{ include "common.toString" $secCtx.runAsUser }}
  {{- end }}
  {{- if hasKey $secCtx "runAsGroup" }}
  runAsGroup: {{ include "common.toString" $secCtx.runAsGroup }}
  {{- end }}
  {{- if hasKey $secCtx "fsGroup" }}
  fsGroup: {{ include "common.toString" $secCtx.fsGroup }}
  {{- end }}
  {{- if hasKey $secCtx "seccompProfile" }}
  seccompProfile:
    {{- toYaml $secCtx.seccompProfile | nindent 4 }}
  {{- else if hasKey $secCtx "seccompType" }}
  seccompProfile:
    type: {{ $secCtx.seccompType }}
  {{- end }}
  {{- with $secCtx.fsGroupChangePolicy }}
  fsGroupChangePolicy: {{ . }}
  {{- end }}
  {{- with $secCtx.supplementalGroups }}
  supplementalGroups:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  {{- with $secCtx.sysctls }}
  sysctls:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  {{- range $key := list "seLinuxOptions" "seLinuxChangePolicy" "supplementalGroupsPolicy" "windowsOptions" "appArmorProfile" }}
  {{- with index $secCtx $key }}
  {{- toYaml (dict $key .) | nindent 2 }}
  {{- end }}
  {{- end }}
{{- end -}}
{{- end -}}

{{/*
Process and render volumes for pods
Supports multiple volume types: pvc, secret, config, emptyDir, hostPath, csi.
An entry without `type` that has a Kubernetes volume source is emitted as is.
Usage: {{ include "common.volumes" .Values.myComponent }}
*/}}
{{- define "common.volumes" }}
{{- if kindIs "map" . }}
{{- $hasVolumes := false }}
{{- if .volumes }}
  {{- $hasVolumes = true }}
{{- end }}
{{- if hasKey . "persistence" }}
  {{- $persistence := .persistence }}
  {{- if and (kindIs "map" $persistence) (gt (len $persistence) 0) }}
    {{- $hasVolumes = true }}
  {{- else if and (kindIs "slice" $persistence) (gt (len $persistence) 0) }}
    {{- $hasVolumes = true }}
  {{- end }}
{{- end }}
{{- if $hasVolumes }}
volumes:
{{- if hasKey . "volumes" }}
{{- range $volume := .volumes }}
  - name: {{ $volume.name }}
{{- $native := false }}
{{- if not $volume.type }}
{{- range $source := list "configMap" "secret" "emptyDir" "projected" "persistentVolumeClaim" "ephemeral" "downwardAPI" "hostPath" "csi" "nfs" "image" }}
{{- if hasKey $volume $source }}{{ $native = true }}{{- end }}
{{- end }}
{{- end }}
{{- if $native }}
    {{- toYaml (omit $volume "name") | nindent 4 }}
{{- else if eq (default "pvc" $volume.type) "pvc" }}
    persistentVolumeClaim:
      claimName: {{ default $volume.name $volume.claimName }}
{{- else if eq $volume.type "secret" }}
    secret:
      secretName: {{ $volume.secretName }}
      {{- if not (kindIs "invalid" $volume.defaultMode) }}
      defaultMode: {{ $volume.defaultMode }}
      {{- end }}
      {{- if hasKey $volume "items" }}
      items:
      {{- range $item := $volume.items }}
        - key: {{ $item.key }}
          path: {{ $item.path }}
          {{- if hasKey $item "mode" }}
          mode: {{ $item.mode }}
          {{- end }}
      {{- end }}
      {{- end }}
      {{- if hasKey $volume "optional" }}
      optional: {{ $volume.optional }}
      {{- end }}
{{- else if eq $volume.type "config" }}
    configMap:
      name: {{ $volume.configMapName }}
      {{- if not (kindIs "invalid" $volume.defaultMode) }}
      defaultMode: {{ $volume.defaultMode }}
      {{- end }}
      {{- if hasKey $volume "items" }}
      items:
      {{- range $item := $volume.items }}
        - key: {{ $item.key }}
          path: {{ $item.path }}
          {{- if hasKey $item "mode" }}
          mode: {{ $item.mode }}
          {{- end }}
      {{- end }}
      {{- end }}
      {{- if hasKey $volume "optional" }}
      optional: {{ $volume.optional }}
      {{- end }}
{{- else if eq $volume.type "emptyDir" }}
    emptyDir:
      {{- if hasKey $volume "medium" }}
      medium: {{ $volume.medium }}
      {{- end }}
      {{- if hasKey $volume "sizeLimit" }}
      sizeLimit: {{ $volume.sizeLimit }}
      {{- end }}
{{- else if eq $volume.type "hostPath" }}
    hostPath:
      path: {{ required "hostPath path is required" $volume.hostPath }}
      {{- with $volume.hostPathType }}
      type: {{ . }}
      {{- end }}
{{- else if eq $volume.type "csi" }}
    csi:
      driver: {{ required "CSI driver is required" $volume.csiDriver }}
      {{- with $volume.readOnly }}
      readOnly: {{ . }}
      {{- end }}
      {{- with $volume.fsType }}
      fsType: {{ . }}
      {{- end }}
      {{- with $volume.volumeAttributes }}
      volumeAttributes: {{ toYaml . | nindent 8 }}
      {{- end }}
{{- else }}
{{- fail (printf "volume %q has unknown type %q. Valid types: pvc (default), secret, config, emptyDir, hostPath, csi. For any other kind leave out `type` and write the volume as Kubernetes does, for example `projected: {...}`" $volume.name $volume.type) }}
{{- end }}
{{- end }}
{{- end }}
{{- if hasKey . "persistence" }}
{{- $persistence := .persistence }}
{{- if kindIs "map" $persistence }}
  - name: {{ default "data" $persistence.name }}
    persistentVolumeClaim:
      claimName: {{ default (default "data" $persistence.name) $persistence.claimName }}
{{- else if kindIs "slice" $persistence }}
{{- range $pvc := $persistence }}
  - name: {{ required "PVC name is required" $pvc.name }}
    persistentVolumeClaim:
      claimName: {{ default $pvc.name $pvc.claimName }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}
