{{/*
=============================================================================
WORKLOAD POD SPEC HELPERS
Shared helpers to render pod specs consistently across workload types.
=============================================================================
*/}}

{{/*
Render a string from a string-or-map image specification.

Supported map shapes:
  { image: "registry/repo:tag" }                     # pre-formatted, used as-is
  { repository: "repo", tag: "1.0" }                 # repo:tag
  { repository: "repo", digest: "sha256:..." }       # repo@sha256:...
  { registry: "ghcr.io", repository: "repo", tag: "1.0" }   # registry/repo:tag
  { name: "...", tag: "..." }                        # alias of `repository`
  { repository: "repo" }                             # repo:<Chart.appVersion>

Usage: {{ include "common.image.toString" $imgValue }}
*/}}
{{- define "common.image.toString" -}}
{{- if kindIs "string" . -}}
{{ . }}
{{- else if kindIs "map" . -}}
  {{- if hasKey . "image" -}}
    {{- if not (kindIs "string" .image) -}}
      {{- fail (printf "Image map field 'image' must be a pre-formatted string (e.g. 'registry/repo:tag'). Got %s. Use 'repository'+'tag' (or 'digest') instead." (kindOf .image)) -}}
    {{- end -}}
{{ .image }}
  {{- else -}}
    {{- $repository := coalesce .repository .name -}}
    {{- if not $repository -}}
      {{- fail "Image map must include either 'image' or 'repository'." -}}
    {{- end -}}
    {{- $registry := default "" .registry -}}
    {{- $base := $repository -}}
    {{- if $registry -}}
      {{- $base = printf "%s/%s" (trimSuffix "/" $registry) $repository -}}
    {{- end -}}
    {{- if .digest -}}
{{ printf "%s@%s" $base .digest }}
    {{- else if .tag -}}
{{ printf "%s:%s" $base (include "common.toString" .tag) }}
    {{- else if .version -}}
{{ printf "%s:%s" $base (include "common.toString" .version) }}
    {{- else -}}
{{- fail (printf "Image %q has no tag, digest, or version, and .Chart.AppVersion is empty. Refusing to render an untagged image." $base) -}}
    {{- end -}}
  {{- end -}}
{{- else -}}
{{- fail "Unsupported image format. Use string or map." -}}
{{- end -}}
{{- end }}

{{/*
Render workload-level annotations (chart-wide global.annotations + werf +
user annotations + optional extra key/value), or emit nothing when no
source is present.

Used by Deployment and StatefulSet renderers (and any future workload
kind that follows the same contract).

Parameters:
  root      — chart root (passed to common.annotations.werf)
  component — component values map (.annotations is honored)
  extra     — optional dict of additional `key: value` annotations to
              merge on top (e.g. `werf.io/replicas-on-creation`)

Emits the full `annotations:` block at the current indent + 2 spaces
(matches the existing call sites at workload metadata level).

Usage:
  {{- $extra := dict }}
  {{- if $shouldEmitReplicasAnn }}{{- $_ := set $extra "werf.io/replicas-on-creation" ($componentValues.scaling.min | toString) }}{{- end }}
  {{- include "common.workload.annotations" (dict "root" $ "component" $componentValues "extra" $extra) | nindent 2 }}
*/}}
{{- define "common.workload.annotations" -}}
{{- $root := default dict .root -}}
{{- $component := default dict .component -}}
{{- $extra := default dict .extra -}}
{{- $werfAnn := include "common.annotations.lifecycle" $root | trim -}}
{{- $userAnn := default dict $component.annotations -}}
{{- /* Collapse the three sources into one map before emitting via
       common.metadata.annotations, same as every other emitter (config,
       secret, pvc, rbac, priorityclass, service) -- rendering them as
       separate blocks wrote a key twice whenever a component overrode a
       werf default (e.g. a Job setting
       `werf.io/failures-allowed-per-replica: "0"`), producing a duplicate
       mapping key. Most YAML parsers take the last one, but strict decoders —
       including `kubectl --validate=strict` and server-side apply — reject the
       manifest outright. Routing through common.metadata.annotations also
       merges argocd.argoproj.io/sync-options as a comma-list union instead of
       last-key-wins, matching the other five emitters. Precedence: chart-wide
       < werf < (component < extra, extra wins on collision). */ -}}
{{- $ownAnn := mergeOverwrite (deepCopy $userAnn) $extra -}}
{{- $ann := include "common.metadata.annotations" (dict "root" $root "defaults" $werfAnn "annotations" $ownAnn) | trim -}}
{{- if $ann }}
  annotations:
    {{- $ann | nindent 4 }}
{{- end -}}
{{- end -}}

{{/*
Resolve the container image for a workload component.
Lookup order:
  1. component.image (string or map). A map without a repository, such as
     {tag: "2.0"}, is layered over a map-form .Values.global.image.
  2. .Values.global.image
  3. .Values.werf.image.app  (legacy)
  4. .Chart.AppVersion, as the tag for repository-only image maps

`.Values.global.imageRegistry` goes in front of a map-form image that sets no
`registry` and whose repository does not start with a registry host.
*/}}
{{- define "common.workload.image" -}}
{{- $root := .root -}}
{{- $component := default dict .component -}}
{{- $cmp := default "" .cmp -}}
{{- $values := omit (default dict (default dict $root).Values) -}}
{{- $globalImage := dig "global" "image" nil $values -}}
{{- $candidate := coalesce $component.image $globalImage (dig "werf" "image" "app" nil $values) -}}
{{- if and (kindIs "map" $component.image) (kindIs "map" $globalImage) -}}
  {{- if and $component.image (not (or $component.image.image $component.image.repository $component.image.name $globalImage.image)) -}}
    {{- /* A version set here replaces the global one in any form: a global digest would win over the tag. */ -}}
    {{- if or $component.image.tag $component.image.version $component.image.digest -}}
      {{- $globalImage = omit $globalImage "tag" "version" "digest" -}}
    {{- end -}}
    {{- $candidate = mergeOverwrite (deepCopy $globalImage) $component.image -}}
  {{- end -}}
{{- end -}}
{{- if empty $candidate -}}
  {{- fail (printf "Unable to resolve image for component '%s'. Tried (in order): component.image, .Values.global.image, .Values.werf.image.app." $cmp) -}}
{{- end -}}
{{- $unset := list nil "" -}}
{{- if and (kindIs "map" $candidate) (not (hasKey $candidate "image")) (has $candidate.tag $unset) (has $candidate.version $unset) (has $candidate.digest $unset) (default "" $root.Chart.AppVersion) -}}
  {{- $candidate = set (deepCopy $candidate) "tag" $root.Chart.AppVersion -}}
{{- end -}}
{{- $registry := dig "global" "imageRegistry" "" $values -}}
{{- if and $registry (kindIs "map" $candidate) -}}
  {{- $repository := coalesce $candidate.repository $candidate.name "" -}}
  {{- if not (or $candidate.image $candidate.registry (regexMatch "^([^/]*[.:][^/]*|localhost)/" $repository)) -}}
    {{- $candidate = set (deepCopy $candidate) "registry" $registry -}}
  {{- end -}}
{{- end -}}
{{ include "common.image.toString" $candidate }}
{{- end }}

{{/*
Resolve `imagePullPolicy`. See `docs/values-reference.md` for resolution order.
*/}}
{{- define "common.workload.imagePullPolicy" -}}
{{- $root := .root -}}
{{- $component := default dict .component -}}
{{- $image := default "" .image -}}
{{- $values := omit (default dict (default dict $root).Values) -}}
{{- $componentImagePullPolicy := "" -}}
{{- if and (kindIs "map" $component) (hasKey $component "image") (kindIs "map" $component.image) -}}
  {{- $componentImagePullPolicy = $component.image.pullPolicy -}}
{{- end -}}
{{- /* Default pull policy is IfNotPresent, but switch to Always when the
     resolved image string ends with ":latest" to avoid stale-cache skew
     across nodes. Explicit override (component.imagePullPolicy or global)
     always wins regardless of tag. The resolved image string is passed in
     by the caller (see render-pod-spec) so we don't re-invoke
     common.workload.image just to peek at the tag. */ -}}
{{- $defaultPolicy := "IfNotPresent" -}}
{{- if hasSuffix ":latest" (trim $image) -}}
  {{- $defaultPolicy = "Always" -}}
{{- end -}}
{{- /* global.image may be a pre-formatted string, which carries no pullPolicy. */ -}}
{{- $globalImage := dig "global" "image" nil $values -}}
{{- $globalImagePullPolicy := "" -}}
{{- if kindIs "map" $globalImage }}{{- $globalImagePullPolicy = $globalImage.pullPolicy }}{{- end -}}
{{- $policy := coalesce $component.imagePullPolicy $componentImagePullPolicy (dig "global" "imagePullPolicy" nil $values) $globalImagePullPolicy (dig "werf" "image" "pullPolicy" nil $values) $defaultPolicy -}}
{{ $policy }}
{{- end }}

{{/*
Fail when extraContainerConfig / extraPodConfig repeats a key the chart renders:
a YAML parser keeps the last one, which silently drops the chart's (a whole
securityContext, say), and strict decoders reject the manifest.

Parameters: cmp, field, extra (the map), rendered (list of rendered sections)
*/}}
{{- define "common.extraConfig.check" -}}
{{- $instead := dict
    "image" "image" "securityContext" (ternary "securityContext.pod" "securityContext.container" (eq .field "extraPodConfig"))
    "readinessProbe" "probes" "livenessProbe" "probes" "startupProbe" "probes"
    "serviceAccountName" "serviceAccount.name" "automountServiceAccountToken" "serviceAccount.automount"
    "terminationGracePeriodSeconds" "terminationGracePeriod" -}}
{{- $rendered := join "\n" .rendered -}}
{{- if hasKey .extra "<<" }}{{- fail (printf "component '%s': %s cannot hold a YAML merge key (<<), which would replace what the chart renders" .cmp .field) }}{{- end -}}
{{- range $key := keys .extra | sortAlpha -}}
{{- if regexMatch (printf "(?m)^%s:" (regexQuoteMeta $key)) $rendered -}}
{{- fail (printf "component '%s': %s.%s repeats a key the chart already renders. Set `%s` on the component instead" $.cmp $.field $key (default $key (index $instead $key))) -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
Render a full pod spec body for a workload.

Toggle flags — all default to false when omitted. For a "full" workload
(Deployment, StatefulSet, DaemonSet) pass all flags as true. Job and
CronJob intentionally omit probes, lifecycle, and termination-grace to
match Kubernetes semantics for short-lived pods.

  includePorts                  — emit container ports block
  includeProbes                 — emit liveness/readiness/startup probes
  includeLifecycle              — emit lifecycle hook block
  includePriorityClassName      — emit priorityClassName
  includeHostAliases            — emit hostAliases
  includeTopologySpreadConstraints — emit topologySpreadConstraints
  includeTerminationGracePeriod — emit terminationGracePeriodSeconds

Canonical "full" toggle set (Deployment / StatefulSet / DaemonSet):
  includePorts: true
  includeProbes: true
  includeLifecycle: true
  includePriorityClassName: true
  includeHostAliases: true
  includeTopologySpreadConstraints: true
  includeTerminationGracePeriod: true

NOTE: Defaulting all toggles to false means a new workload kind that
forgets a flag will silently emit pods without that section. Long-lived
workloads avoid this by using the `common.workload.fullToggles` preset
(single source of the 7-flag "full" set); Job/CronJob still opt in to the
subset they need. Inverting the underlying defaults to true is deferred
because it would flip golden output for Job/CronJob variants.

Usage:
{{ include "common.workload.podSpec" (dict
  "root" $
  "component" $componentValues
  "svc" $svc
  "cmp" $cmp
  "env" $env
  "includePorts" true
  "includeProbes" true
  "includeLifecycle" true
  "includePriorityClassName" true
  "includeHostAliases" true
  "includeTopologySpreadConstraints" true
  "includeTerminationGracePeriod" true
) }}
*/}}
{{/*
Canonical "full" pod-spec toggle set for long-lived workloads
(Deployment / StatefulSet / DaemonSet). Centralizes the 7 include* flags
so they aren't triplicated at each call site. Returns YAML to be merged
into the podSpec args via `fromYaml`.

Usage:
  {{- include "common.workload.podSpec" (merge (dict
      "root" $ "component" $componentValues "svc" $svc "cmp" $cmp "env" $env)
      (include "common.workload.fullToggles" . | fromYaml)) | nindent 6 }}
*/}}
{{- define "common.workload.fullToggles" -}}
includePorts: true
includeProbes: true
includeLifecycle: true
includePriorityClassName: true
includeHostAliases: true
includeTopologySpreadConstraints: true
includeTerminationGracePeriod: true
{{- end -}}
{{- define "common.workload.podSpec" -}}
{{- $root := .root -}}
{{- $component := .component -}}
{{- $svc := .svc -}}
{{- $cmp := .cmp -}}
{{- $env := .env -}}
{{- $includePorts := default false .includePorts -}}
{{- $includeProbes := default false .includeProbes -}}
{{- $includeLifecycle := default false .includeLifecycle -}}
{{- $includePriorityClassName := default false .includePriorityClassName -}}
{{- $includeHostAliases := default false .includeHostAliases -}}
{{- $includeTopologySpreadConstraints := default false .includeTopologySpreadConstraints -}}
{{- $includeTerminationGracePeriod := default false .includeTerminationGracePeriod -}}
{{- /* StatefulSet renders `persistence` as volumeClaimTemplates; emitting the
       same entries under pod `volumes:` would collide on volume name at
       admission. The flag drops persistence from the volumes section only —
       volumeMounts still pick it up so containers mount the claimed PVCs. */ -}}
{{- $volumesComponent := ternary (omit $component "persistence") $component (default false .persistenceAsClaimTemplate) -}}
{{- /* chart.pvc names the PVC of a nameless map-form `persistence` after the
       component, while the pod claims "data". Neither name can be switched
       silently (one of the two volumes holds the data), so ask. Without a
       `size`, which chart.pvc requires, the entry mounts a PVC this chart does
       not create, and Job/CronJob persistence is never read by chart.pvc. */ -}}
{{- if and $includeProbes (kindIs "map" $volumesComponent.persistence) -}}
  {{- with $volumesComponent.persistence -}}
    {{- if and .size (not .name) (not .claimName) -}}
      {{- fail (printf "component '%s': persistence sets neither name nor claimName, so the pod would mount the PVC \"data\" while chart.pvc creates \"%s\". Set persistence.claimName to \"%s\" to mount the PVC the chart creates, or to \"data\" to keep mounting an existing PVC of that name" $cmp $cmp $cmp) -}}
    {{- end -}}
  {{- end -}}
{{- end -}}
{{- /* `extraPodConfig.containers` would emit a second `containers:` key as a
       sibling of the one below; YAML last-key-wins then silently drops the main
       container, deploying a pod with no app container. Reject it loudly and
       point at the supported `sidecars:` map. */ -}}
{{- if and (kindIs "map" $component) (kindIs "map" $component.extraPodConfig) (hasKey $component.extraPodConfig "containers") -}}
  {{- fail (printf "component %q: extraPodConfig.containers collides with the pod's own containers list (last-key-wins silently drops the main container). Add long-running containers via `sidecars:` instead." $cmp) -}}
{{- end -}}
{{- range $key := list "volumes" "topologySpreadConstraints" "sidecars" "initContainers" -}}
  {{- include "common.requireItems" (dict "path" (printf "component '%s': %s" $cmp $key) "list" (index $component $key)) -}}
{{- end -}}
{{- $globalValues := default dict $root.Values.global -}}
{{- range $key := list "configs" "secrets" -}}
  {{- include "common.requireItems" (dict "path" (printf "component '%s': envFrom.%s" $cmp $key) "list" (index (default dict $component.envFrom) $key)) -}}
  {{- include "common.requireItems" (dict "path" (printf "global.envFrom.%s" $key) "list" (index (default dict $globalValues.envFrom) $key)) -}}
{{- end -}}
{{- $pc := "" -}}
{{- $ha := "" -}}
{{- if $includePriorityClassName -}}
  {{- $pc = include "common.priorityClassName" $component | trim -}}
  {{- if $pc -}}
{{ $pc }}
{{ end -}}
{{- end -}}
{{- if $includeHostAliases -}}
  {{- $ha = include "common.hostAliases" $component | trim -}}
  {{- if $ha -}}
{{ $ha }}
{{ end -}}
{{- end -}}
{{- /* F10: resolve image string ONCE; share with imagePullPolicy so the
       :latest-suffix check doesn't re-invoke common.workload.image. */ -}}
{{- $imageStr := include "common.workload.image" (dict "root" $root "component" $component "cmp" $cmp) -}}
containers:
  - name: {{ $cmp }}
    image: {{ $imageStr }}
    imagePullPolicy: {{ include "common.workload.imagePullPolicy" (dict "root" $root "component" $component "image" $imageStr) | quote }}
    {{- /* Table-driven, like the pod sections below: order is the field order. */ -}}
    {{- $container := list
        (include "common.command" $component | trim)
        (include "common.args" $component | trim)
        (ternary (include "common.ports" $component | trim) "" $includePorts)
        (include "common.envFrom" (dict "svc" $component "global" (default dict $root.Values.global) "root" $root) | trim)
    -}}
    {{- /* F2: pass a curated context (Values/Release/Chart + componentValues)
           so consumer env templates can read root .Values without exposing
           the full chart root (sibling components, helm built-ins). */ -}}
    {{- $container = append $container (include "common.envs" (dict "Values" $root.Values "Release" $root.Release "Chart" $root.Chart "componentValues" $component "cmp" $cmp) | trim) -}}
    {{- $container = append $container (include "common.resources" $component | trim) -}}
    {{- if $includeProbes -}}
    {{- $container = append $container (include "common.probes" (merge (deepCopy $component) (dict "_root" $root "_cmp" $cmp)) | trim) -}}
    {{- end -}}
    {{- $container = append $container (include "common.container.securityContext" (dict "root" $root "component" $component) | trim) -}}
    {{- if $includeLifecycle -}}
    {{- $container = append $container (include "common.lifecycle" $component | trim) -}}
    {{- end -}}
    {{- $container = append $container (include "common.volumeMounts" $component | trim) -}}
    {{- range $section := $container }}
    {{- if $section }}
    {{- $section | nindent 4 }}
    {{- end }}
    {{- end }}
    {{- with $component.extraContainerConfig }}
    {{- include "common.extraConfig.check" (dict "cmp" $cmp "field" "extraContainerConfig" "extra" . "rendered" (prepend $container "name:\nimage:\nimagePullPolicy:")) }}
    {{- toYaml . | nindent 4 }}
    {{- end }}
{{- /* Sidecars are appended to THIS containers list, after the main container,
       so the app container is always present. */ -}}
{{- $sidecars := include "common.extraContainers" (dict "component" $component "root" $root) | trim }}
{{- if $sidecars }}
{{ $sidecars | indent 2 }}
{{- end }}
{{- $ic := include "common.initContainers" (dict "component" $component "root" $root) | trim }}
{{- if $ic }}
{{ $ic }}
{{- end }}
{{- with .restartPolicy }}
restartPolicy: {{ . | quote }}
{{- end }}
{{- if $includeTerminationGracePeriod }}
{{- /* 30 only when unset/null: `default` would also replace an explicit 0 (kill immediately). */}}
terminationGracePeriodSeconds: {{ ternary 30 $component.terminationGracePeriod (kindIs "invalid" $component.terminationGracePeriod) }}
{{- end }}
{{- /* Table-driven emission of pod-spec sections. Each entry is the
       already-rendered & trimmed section body; empty entries are skipped.
       Order is significant — it dictates the YAML field order in the
       rendered pod spec. */ -}}
{{- $sections := list
    (include "common.pod.securityContext" (dict "root" $root "component" $component) | trim)
    (include "common.tolerations" (dict "component" $component "root" $root) | trim)
    (include "common.affinity" (dict "val" $component "svc" $svc "cmp" $cmp "env" $env "root" $root) | trim)
    (include "common.serviceAccount" (dict "component" $component "root" $root "cmp" $cmp) | trim)
    (include "common.volumes" $volumesComponent | trim)
    (include "common.nodeSelector" $component | trim)
    (include "common.imagePullSecrets" (dict "component" $component "root" $root) | trim)
-}}
{{- if $includeTopologySpreadConstraints -}}
  {{- $sections = append $sections (include "common.topologySpreadConstraints" (dict "component" $component "matchLabels" (include "common.labels.matchLabels" (dict "svc" $svc "cmp" $cmp "Values" $root.Values "Release" $root.Release))) | trim) -}}
{{- end -}}
{{- $sections = append $sections (include "common.podRuntime" $component | trim) -}}
{{- range $section := $sections }}
{{- if $section }}
{{ $section }}
{{- end }}
{{- end }}
{{- with $component.extraPodConfig }}
{{- $always := list "containers:" (ternary "restartPolicy:" "" (not (empty $.restartPolicy))) (ternary "terminationGracePeriodSeconds:" "" $includeTerminationGracePeriod) }}
{{- include "common.extraConfig.check" (dict "cmp" $cmp "field" "extraPodConfig" "extra" . "rendered" (concat $always (list $pc $ha $ic) $sections)) }}
{{ toYaml . }}
{{- end }}
{{- end -}}
