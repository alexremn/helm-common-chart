{{/*
=============================================================================
HELPER FUNCTIONS
This file contains utility functions for configs, secrets, and other operations.
=============================================================================
*/}}

{{/*
Generate a random hexadecimal string of a specified length.
Usage: {{ include "randHex" 16 }}
*/}}
{{- define "randHex" -}}
    {{- $base := "0123456789abcdef" -}}
    {{- $result := "" -}}
    {{- range $i := until . -}}
        {{- /* `randNumeric 1` returns "0".."9" and never picks a..f, so draw a
               6-digit crypto-random number and reduce it mod 16. The digits are
               prefixed with "1" before parsing: Sprig's `int` infers the base from
               the prefix, so a draw with a leading "0" would otherwise be read as
               octal (or fail to parse and become 0) and skew the distribution
               toward index 0. 1,000,000 mod 16 == 0, so the prefix does not
               change the residue and the result is exactly uniform. */ -}}
        {{- $idx := mod (printf "1%s" (randNumeric 6) | int) 16 | int -}}
        {{- $result = print $result (substr $idx (add $idx 1 | int) $base) -}}
    {{- end -}}
    {{- $result -}}
{{- end -}}

{{/*
=============================================================================
CONFIG OPERATORS
=============================================================================
*/}}

{{/*
Define a config value, with lookup for existing values.

`type` selects the output shape, mirroring secrets.retrieve / secrets.define:
  full  (default)  KEY: "value"   — a ready ConfigMap data line
  value            value          — the bare string, for composing inside a
                                    tpl'd value or another helper

Usage: {{ include "config.define" (dict "root" $ "name" "config-name" "key" "KEY_NAME" "value" "default-value" "ns" .Release.Namespace "type" "full") }}
*/}}
{{- define "config.define" -}}
  {{- include "common.argocd.requireCluster" (dict "root" (default dict .root) "helper" "config.define" "detail" "pass an explicit `value`, or use `configs.<name>.data`") -}}
  {{- $type       := default "full" .type -}}
  {{- if not (has $type (list "full" "value")) -}}
    {{- fail (printf "config.define: unknown type %q; expected \"full\" or \"value\"" $type) -}}
  {{- end -}}
  {{- $name       := default "config" .name -}}
  {{- $key        := required "Key is required" .key -}}
  {{- $namespace  := .ns | default "" -}}
  {{- $value      := .value -}}
  {{- $configMap  := (lookup "v1" "ConfigMap" $namespace $name).data -}}
  {{- if and $configMap (index $configMap $key) -}}
    {{- $value = index $configMap $key -}}
  {{- end -}}
  {{- if eq $type "value" -}}
    {{- include "common.toString" $value -}}
  {{- else -}}
    {{- printf "%s: %s" $key (include "common.toString" $value | quote) -}}
  {{- end -}}
{{- end -}}

{{/*
=============================================================================
SECRET OPERATORS
=============================================================================
*/}}

{{/*
Generate external secret data entries.

`values` accepts two shapes:

  list — the remote field name is also the key written into the Secret:
    (dict "key" "path/to/secret" "values" (list "TOKEN" "API_KEY"))

  map  — <secretKey>: <remoteProperty>, for when the key the workload expects
         differs from the field name in the store:
    (dict "key" "path/to/secret" "values" (dict "CA_CERT" "ca-certificate"))

Map keys are emitted in sorted order so renders stay byte-stable regardless of
Go's map iteration.

Usage: {{ include "secrets.generate" (dict "key" "secret-key" "values" (list "property1" "property2")) }}
*/}}
{{- define "secrets.generate" -}}
{{- $key := .key -}}
{{- $values := .values -}}
{{- if kindIs "map" $values -}}
{{- range $secretKey := keys $values | sortAlpha }}
  - secretKey: {{ $secretKey }}
    remoteRef:
      key: {{ $key }}
      property: {{ index $values $secretKey }}
{{- end -}}
{{- else -}}
{{- range $value := $values }}
  - secretKey: {{ $value }}
    remoteRef:
      key: {{ $key }}
      property: {{ $value }}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
Retrieve a secret value from Kubernetes.

Resolution is offline / Helm-only: uses the `lookup` template function,
which only sees Secrets that already exist in the target cluster at the
time `helm template`/`upgrade` runs. There is no fetch against an
external secret store (AWS Secrets Manager, Vault, ESO etc.); for that
flow see `secrets.retrieve.external` or the ExternalSecret renderer.

If the Secret does not exist, an empty string (or `KEY: ""` when
`type=full`) is returned silently — `helm install --dry-run` will not
fail. This is intentional for bootstrapping new clusters; callers that
need the value to exist must guard externally.

Usage: {{ include "secrets.retrieve" (dict "root" $ "name" "secret-name" "key" "KEY_NAME" "type" "full" "ns" .Release.Namespace) }}
*/}}
{{- define "secrets.retrieve" -}}
  {{- include "common.argocd.requireCluster" (dict "root" (default dict .root) "helper" "secrets.retrieve" "detail" "manage the secret with chart.extsecret") -}}
  {{- $type       := default "full" .type -}}
  {{- $name       := default "secrets" .name -}}
  {{- $key        := required "Key is required" .key -}}
  {{- $namespace  := .ns | default "" -}}
  {{- $secret     := (lookup "v1" "Secret" $namespace $name).data -}}
  {{- if and $secret (index $secret $key) -}}
    {{- $value := index $secret $key | b64dec -}}
    {{- if eq $type "full" -}}
      {{- printf "%s: %s" $key ($value | toString | quote) -}}
    {{- else if eq $type "value" -}}
      {{- $value -}}
    {{- end -}}
  {{- else -}}
    {{- if eq $type "full" -}}
      {{- printf "%s: %s" $key (quote "") -}}
    {{- else if eq $type "value" -}}
      {{- "" -}}
    {{- end -}}
  {{- end -}}
{{- end -}}

{{/*
Define a secret value with generator and lookup capability.

Like `secrets.retrieve`, the lookup is offline / Helm-only and only
resolves against Secrets already present in the cluster. If the Secret
does not exist, a generated value is emitted (random 64-char alphanum
when `var=base`; random hex when `var=hex`) — and that generated value
will *change on every render*, so consuming workloads will see token
drift unless the underlying Secret is created before the next upgrade.

Use this for first-install bootstrap of secrets that the cluster will
then own. Do not use as a long-running source of truth.

`generate` (default true) controls whether a missing value is randomly
generated at all; with `generate: false` and no existing/supplied value,
the key is emitted empty rather than filled with a random.

Usage: {{ include "secrets.define" (dict "root" $ "name" "secret-name" "key" "KEY_NAME" "value" "default-value" "type" "full" "var" "base" "generate" true "ns" .Release.Namespace) }}
*/}}
{{- define "secrets.define" -}}
  {{- $type       := default "full" .type -}}
  {{- $var        := default "base" .var -}}
  {{- $name       := default "secrets" .name -}}
  {{- $key        := required "Key is required" .key -}}
  {{- $namespace  := .ns | default "" -}}
  {{- $value      := .value -}}
  {{- /* `generate: false` turns this into a pure read-back: existing Secret
         value, else the supplied `value`, else empty — never a random. A nil
         `value` is coerced to "" so the empty case renders as an empty
         string rather than the literal "<nil>". */ -}}
  {{- $generate   := ne .generate false -}}
  {{- $value = include "common.toString" $value -}}
  {{- include "common.argocd.requireCluster" (dict "root" (default dict .root) "helper" "secrets.define" "detail" "pass an explicit `value`, or manage the secret with chart.extsecret") -}}
  {{- if and $generate (or (not $value) (eq $value "")) -}}
    {{- if eq $var "base" -}}
      {{- $value = randAlphaNum 64 -}}
    {{- else if eq $var "hex" -}}
      {{- $value = (include "randHex" 64) -}}
    {{- end -}}
  {{- end -}}
  {{- if and $key $name -}}
    {{- $secret := (lookup "v1" "Secret" $namespace $name).data -}}
    {{- if and $secret (index $secret $key) -}}
      {{- $value := index $secret $key | b64dec -}}
      {{- if eq $type "full" -}}
        {{- printf "%s: %s" $key ($value | toString | quote) -}}
      {{- else if eq $type "value" -}}
        {{- $value -}}
      {{- end -}}
    {{- else -}}
      {{- if eq $type "full" -}}
        {{- printf "%s: %s" $key ($value | toString | quote) -}}
      {{- else if eq $type "value" -}}
        {{- $value -}}
      {{- end -}}
    {{- end -}}
  {{- else -}}
    {{- if eq $type "full" -}}
      {{- printf "%s: %s" $key ($value | toString | quote) -}}
    {{- else if eq $type "value" -}}
      {{- $value -}}
    {{- end -}}
  {{- end -}}
{{- end -}}

{{/*
Retrieve a secret across namespaces with fallback support
Usage: {{ include "secrets.retrieve.external" (dict "root" $ "key" "KEY_NAME" "base" (dict "name" "base-secret" "ns" "default") "ext" (dict "name" "external-secret" "ns" "external-ns")) }}
*/}}
{{- define "secrets.retrieve.external" -}}
  {{- include "common.argocd.requireCluster" (dict "root" (default dict .root) "helper" "secrets.retrieve.external" "detail" "manage the secret with chart.extsecret") -}}
  {{- $key                := required "Key is required" .key -}}
  {{- $nameBase           := default "secrets" .base.name -}}
  {{- $namespaceBase      := .base.ns -}}
  {{- $secretBase         := (lookup "v1" "Secret" $namespaceBase $nameBase).data -}}
  {{- $nameExt            := default "secrets" .ext.name -}}
  {{- $namespaceExternal  := .ext.ns -}}
  {{- $secretExternal     := (lookup "v1" "Secret" $namespaceExternal $nameExt).data -}}
  {{- if and $secretBase (index $secretBase $key) -}}
    {{- $value := index $secretBase $key | b64dec -}}
    {{- printf "%s: %s" $key ($value | toString | quote) -}}
  {{- else if and $secretExternal (index $secretExternal $key) -}}
    {{- $value := index $secretExternal $key | b64dec -}}
    {{- printf "%s: %s" $key ($value | toString | quote) -}}
  {{- else -}}
    {{- printf "%s: %s" $key (quote "") -}}
  {{- end -}}
{{- end -}}

{{/*
Remove the hardening keys a securityContext leaves empty, `capabilities:` and
its `drop:` included, so that they keep the inherited value instead of erasing
it. Writes into its argument: pass a deepCopy.
*/}}
{{- define "common._securityContext.pruneEmpty" -}}
{{- range $key := list "allowPrivilegeEscalation" "readOnlyRootFilesystem" "runAsNonRoot" "seccompProfile" "seccompType" "appArmorProfile" "supplementalGroupsPolicy" -}}
{{- $value := index $ $key -}}
{{- if or (kindIs "invalid" $value) (eq (toString $value) "") }}{{- $_ := unset $ $key }}{{- end -}}
{{- end -}}
{{- if kindIs "map" .capabilities -}}
{{- include "common.requireItems" (dict "path" "securityContext capabilities.drop" "list" .capabilities.drop) -}}
{{- $drop := .capabilities.drop -}}
{{- if or (kindIs "invalid" $drop) (eq (toString $drop) "") -}}
{{- $_ := unset .capabilities "drop" -}}
{{- else -}}
{{- $valid := kindIs "slice" $drop -}}
{{- range ternary $drop list $valid }}{{- if not (and (kindIs "string" .) (regexMatch "^[A-Za-z_]+$" (toString .))) }}{{- $valid = false }}{{- end }}{{- end -}}
{{- if not $valid }}{{- fail "securityContext capabilities.drop must be a list of capability names, such as [ALL]" }}{{- end -}}
{{- end -}}
{{- else if not .capabilities -}}
{{- $_ := unset . "capabilities" -}}
{{- end -}}
{{- end -}}

{{/*
Build a merged securityContext map for the requested scope ("pod" or
"container"). Used by `common.pod.securityContext` and
`common.container.securityContext`; both share the merge logic and
differ only in scope key and the set of override keys.

Returns the YAML-marshaled merged map (use `fromYaml` to consume).

Parameters:
  scope         — "pod" or "container"
  root          — chart root (for security posture + global lookups)
  component     — component values map (reads .securityContext.<scope>)
  input         — for the legacy unwrapped call shape, the raw input
                  map whose top-level <overrideKeys> are layered last
  overrideKeys  — list of top-level keys honored on unwrapped input
  wrapped       — true when called with the new dict shape (skips
                  the override-keys layering)
*/}}
{{- define "common._securityContext.merge" -}}
{{- $scope := required "common._securityContext.merge: scope is required" .scope -}}
{{- $root := default dict .root -}}
{{- $component := default dict .component -}}
{{- $input := default dict .input -}}
{{- $overrideKeys := default (list) .overrideKeys -}}
{{- $wrapped := default false .wrapped -}}
{{- $secCtx := dict -}}
{{- $security := include "common.security" $root -}}
{{- $secDefaults := index (include "common.security.defaults" $root | fromYaml) $security -}}
{{- if kindIs "map" $secDefaults -}}
  {{- $_ := mergeOverwrite $secCtx (deepCopy (dig $scope dict $secDefaults)) -}}
{{- end -}}
{{- $values := omit (default dict (default dict $root).Values) -}}
{{- $globalSecCtx := dig "global" "securityContext" $scope dict $values -}}
{{- if kindIs "map" $globalSecCtx -}}
  {{- $layer := deepCopy $globalSecCtx -}}
  {{- include "common._securityContext.pruneEmpty" $layer -}}
  {{- $_ := mergeOverwrite $secCtx $layer -}}
{{- end -}}
{{- if and (kindIs "map" $component) (hasKey $component "securityContext") -}}
  {{- $compSec := $component.securityContext -}}
  {{- if and (kindIs "map" $compSec) (hasKey $compSec $scope) (kindIs "map" (index $compSec $scope)) -}}
    {{- $layer := deepCopy (index $compSec $scope) -}}
    {{- include "common._securityContext.pruneEmpty" $layer -}}
    {{- $_ := mergeOverwrite $secCtx $layer -}}
  {{- end -}}
{{- end -}}
{{- if and (not $wrapped) (kindIs "map" $input) -}}
  {{- $layer := dict -}}
  {{- range $key := $overrideKeys -}}
    {{- if hasKey $input $key }}{{- $_ := set $layer $key (index $input $key) }}{{- end -}}
  {{- end -}}
  {{- $layer = deepCopy $layer -}}
  {{- include "common._securityContext.pruneEmpty" $layer -}}
  {{- /* `capabilities` replaces the inherited map here, so an empty drop has to
         bring the inherited one along. */ -}}
  {{- if and (kindIs "map" $layer.capabilities) (hasKey $input.capabilities "drop") (not (hasKey $layer.capabilities "drop")) -}}
    {{- with (default dict $secCtx.capabilities).drop }}{{- $_ := set $layer.capabilities "drop" . }}{{- end -}}
  {{- end -}}
  {{- if not $layer.capabilities }}{{- $_ := unset $layer "capabilities" }}{{- end -}}
  {{- range $key, $value := $layer }}{{- $_ := set $secCtx $key $value }}{{- end -}}
{{- end -}}
{{ toYaml $secCtx }}
{{- end -}}

{{/*
Emit a YAML field from a source map, conditionally.

Replaces the "if hasKey emit toYaml" passthrough boilerplate scattered
across container/pod helpers. Skips emission entirely when the source
map does not have the key.

Parameters:
  src      — source dict (typically a component values map)
  key      — key to look up in src
  emitAs   — output field name (defaults to key)
  scalar   — true to emit `field: <value>` instead of `field: |yaml|`
             (use for primitives like priorityClassName)

Usage:
  {{- include "common.passthroughField" (dict "src" . "key" "lifecycle") }}
  {{- include "common.passthroughField" (dict "src" . "key" "priorityClassName" "scalar" true) }}
*/}}
{{- define "common.passthroughField" -}}
{{- $src := .src -}}
{{- $key := required "common.passthroughField: key is required" .key -}}
{{- $emitAs := default $key .emitAs -}}
{{- $scalar := default false .scalar -}}
{{- if and (kindIs "map" $src) (hasKey $src $key) -}}
{{- $val := index $src $key }}
{{- if $scalar }}
{{ $emitAs }}: {{ include "common.toString" $val | quote }}
{{- else }}
{{ $emitAs }}: {{ toYaml $val | nindent 2 }}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
A component's values as YAML, wherever the component is declared: top level,
`cronjobs`, `jobs` or `scaledJobs`, first hit wins (the order
common.selectorLabels uses). For the resources a job needs next to itself:
ServiceAccount, RBAC, NetworkPolicy. With `omitDisabled`, which chart.all sets,
an `enabled: false` component does not count.
Usage: {{- $componentValues := include "common.component.values" . | fromYaml }}
*/}}
{{- define "common.component.values" -}}
{{- $key := include "common.cmp.valuesKey" .cmp -}}
{{- $found := dict -}}
{{- range $holder := list .Values .Values.cronjobs .Values.jobs .Values.scaledJobs -}}
{{- if and (not $found) (kindIs "map" $holder) -}}
{{- $candidate := index $holder $key -}}
{{- if kindIs "map" $candidate -}}
{{- if not (and $.omitDisabled (eq (toString $candidate.enabled) "false")) }}{{- $found = $candidate }}{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- toYaml $found -}}
{{- end -}}

{{/*
"true" when an optional resource's config map is set and not `enabled: false`.
Usage: {{- if include "common.enabled" $componentValues.hpa }}
*/}}
{{- define "common.enabled" -}}
{{- if and (kindIs "map" .) . -}}{{- if ne (dig "enabled" true .) false -}}true{{- end -}}{{- end -}}
{{- end -}}

{{/*
"true" when the component has a ServiceAccount to run as: chart.serviceaccount
creates it (unless `enabled` or `create` is false), or an externally managed
one is named.
Usage: {{- if include "common.serviceAccount.exists" $componentValues }}
*/}}
{{- define "common.serviceAccount.exists" -}}
{{- $sa := dict -}}
{{- if kindIs "map" .serviceAccount }}{{- $sa = .serviceAccount }}{{- end -}}
{{- if or (and (ne (dig "enabled" true $sa) false) (ne (dig "create" true $sa) false)) (dig "name" "" $sa) -}}true{{- end -}}
{{- end -}}

{{/*
"true" when the component declares its own RBAC rules.
Usage: {{- if include "common.rbac.declared" $componentValues }}
*/}}
{{- define "common.rbac.declared" -}}
{{- if or (default dict .rbac).role (default dict .rbacCluster).clusterRole -}}true{{- end -}}
{{- end -}}

{{/*
Resolve the ServiceAccount name for a component.

Single source of truth for both the pod side (`spec.serviceAccountName`)
and the RBAC side (RoleBinding/ClusterRoleBinding `subjects[].name`).
The two must agree; resolving them through this helper prevents the
pod-side literal `"default"` from drifting away from the RBAC-side
`serviceAccount.name` resolution.

Usage:
  {{ include "common.serviceAccountName" (dict "component" .componentValues "fallback" $cmp) }}

Resolution order:
  1. .component.serviceAccount.name (explicit override)
  2. .fallback (caller-supplied default, typically the component name)
*/}}
{{- define "common.serviceAccountName" -}}
{{- $component := default dict .component -}}
{{- $fallback := required "common.serviceAccountName: fallback is required" .fallback -}}
{{- (default dict $component.serviceAccount).name | default $fallback -}}
{{- end -}}

{{/*
Deterministic resource name "<name>-<suffix>". Unlike `common.generateName`
(which is RANDOM), this is STABLE across renders and REQUIRES an explicit
`suffix` — a deterministic, content-derived string. Under plain Helm
`.Release.Revision` works; under ArgoCD it is ALWAYS 1 (ArgoCD renders with
install semantics), so the name never changes and the Job silently stops
re-running. Prefer an image tag or digest, or the sha256 from
common.configChecksum. Under `deployTool: argocd`, prefer `jobs.<name>.hook`
over name suffixing entirely. Use for Job /
CronJob names that must not churn on every `helm upgrade`.
Usage: {{ include "generateName" (dict "name" "migrate" "suffix" .Values.image.tag) }}
*/}}
{{- define "generateName" -}}
  {{- $name := required "Name is required" .name }}
  {{- $suffix := .suffix }}
  {{- if not $suffix }}
    {{- $suffix = required "generateName: suffix is required (pass a deterministic, content-derived string such as an image tag or digest; .Release.Revision is always 1 under ArgoCD)" .suffix }}
  {{- end }}
  {{- printf "%s-%s" $name (include "common.toString" $suffix) }}
{{- end -}}
