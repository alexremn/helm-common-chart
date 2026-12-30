{{/*
=============================================================================
EXTERNAL SECRET TEMPLATE
This template renders an ExternalSecret for the external-secrets.io operator.

Usage: {{ include "chart.extsecret" (dict "svc" "app-name" "cmp" "component" "Values" .Values) }}
=============================================================================
*/}}

{{- define "secrets.dict.generated" }}{{- end }}
{{- define "secrets.dict.common" }}{{- end }}
{{- define "secrets.dict.default" }}{{- end }}
{{- define "secrets.dict.production" }}{{- end }}
{{- define "secrets.dict.staging" }}{{- end }}
{{- define "secrets.dict.review" }}{{- end }}
{{- define "secrets.dict.demo" }}{{- end }}
{{- define "secrets.dict.dev" }}{{- end }}
{{- define "secrets.dict.sandbox" }}{{- end }}

{{/*
Returns the list of environments where pre-install hook annotations
should be added. Default: empty list (no hook annotation).
Consumers opt in via `global.hooks.preInstallEnvironments: [staging, prod]`.
*/}}
{{- define "secrets.annotations.default" }}
{{- $env := .env }}
{{- $values := omit (default dict .Values) }}
{{- /* `force-sync` drives ESO to re-reconcile when its value changes.
       Default: per-render `now` timestamp so ESO always reconciles on upgrade.
       Opt out with `global.externalSecrets.forceSync: false`, which falls
       back to a stable per-revision value (noise-free diffs, no churn).

       Under `deployTool: argocd` the annotation is omitted entirely: the
       repo-server re-renders on every reconcile, so a timestamp is permanent
       drift, and the per-revision fallback is the frozen constant "1"
       (ArgoCD always installs at revision 1) — a stale secret rather than a
       sync loop. ESO's own refreshInterval is the reconcile trigger there. */ -}}
{{- $tool := include "common.deployTool" . }}
{{- $isArgoCD := eq $tool "argocd" }}
{{- $forceSync := dig "global" "externalSecrets" "forceSync" (not $isArgoCD) $values }}
{{- /* Three outcomes, two conditions. `eq $forceSync $isArgoCD` reads oddly but is
       exact: it is true precisely when the two booleans AGREE, which is the stable
       per-revision case in both of its forms — opted OUT under helm/werf, or opted
       IN under argocd. Full truth table:

         dialect      forceSync   ->  emitted
         helm/werf    unset(true)     force-sync: <now>          (per-deploy trigger)
         helm/werf    true           force-sync: <now>
         helm/werf    false          force-sync: <Release.Revision>   (stable, no diff noise)
         argocd       unset(false)   nothing                     (a timestamp is permanent drift)
         argocd       true           force-sync: <Release.Revision>   (asked for the annotation, not drift)
         argocd       false          nothing

       Do NOT collapse this to `if and $forceSync (not $isArgoCD) / else if $forceSync`:
       that leaves helm/werf + explicit false with no branch at all, silently dropping
       the annotation and breaking tests/golden/baseline-schema-global.out. */ -}}
{{- if eq $forceSync $isArgoCD }}
{{- $rev := "1" }}
{{- if .Release }}{{- $rev = .Release.Revision | toString }}{{- end }}
force-sync: {{ $rev | quote }}
{{- else if $forceSync }}
force-sync: {{ now | quote }}
{{- end }}
{{- $hookEnvs := dig "global" "hooks" "preInstallEnvironments" (list) $values }}
{{- $hooksEnabled := dig "global" "hooks" "enabled" nil $values }}
{{- $hookWanted := and (ne $hooksEnabled false) (has $env $hookEnvs) }}
{{- $weight := dig "global" "ordering" "secretWeight" (dig "werf" "secretWeight" "-1" $values) $values }}
{{- if $hookWanted }}{{- $weight = dig "global" "hooks" "weight" "-5" $values }}{{- end }}
{{- if and $hookWanted (ne $tool "argocd") }}
helm.sh/hook: pre-install,pre-upgrade
helm.sh/hook-weight: {{ $weight | quote }}
{{- else }}
{{- $ordering := include "common.annotations.ordering" (dict "root" . "weight" $weight) | trim }}
{{- if $ordering }}
{{ $ordering }}
{{- end }}
{{- end }}
{{- end }}

{{/*
The target Secret's template built from `secrets.<name>.generated`
(`data` YAML text, `includes`, `templateData` map, `mergePolicy`).
chart.extsecret places it under spec.target.
*/}}
{{- define "secrets.external.generated" }}
{{- $val := dig "generated" "" . }}
{{- if $val }}
template:
  mergePolicy: {{ dig "mergePolicy" "Merge" $val }}
  engineVersion: v2
  data:
  {{ default "" $val.data | nindent 4 }}
  {{ range $inc := $val.includes }}
  {{- $envSecretsTemplate := printf "secrets.dict.%s" $inc }}
  {{ include $envSecretsTemplate $ | nindent 4 }}
  {{- end }}
  {{- if $val.templateData }}
    {{ include "common.annotations" (dict "annotations" $val.templateData) | nindent 4 }}
  {{- end }}
{{- end }}
{{- end }}

{{- define "chart.extsecret" }}
{{- $svc := include "common.appName" . | trim }}
{{- $cmp := include "common.componentName" . | trim }}
{{- $env := include "common.environment" . | trim }}
{{- $secrets := .Values.secrets }}
{{- $values := omit (default dict .Values) }}
{{- $globalStore := dig "global" "secretStore" "" $values }}
{{- /* ExternalSecret apiVersion. `external-secrets.io/v1` is the default (ESO
       >= 0.14.0). Clusters running ESO 0.9.x-0.13.x only serve `v1beta1`;
       set `global.externalSecrets.apiVersion: external-secrets.io/v1beta1`
       there. Validated so a typo fails loudly instead of at admission. */ -}}
{{- $esoApiVersion := dig "global" "externalSecrets" "apiVersion" "external-secrets.io/v1" $values }}
{{- if not (has $esoApiVersion (list "external-secrets.io/v1" "external-secrets.io/v1beta1")) }}
{{- fail (printf "invalid global.externalSecrets.apiVersion %q; must be external-secrets.io/v1 or external-secrets.io/v1beta1" $esoApiVersion) }}
{{- end }}
{{- $labelCtx := dict "svc" $svc "cmp" $cmp "env" $env "Values" .Values "Release" .Release "Chart" .Chart }}

{{- /* Elsewhere force-sync reconciles on every deploy. ArgoCD gets no force-sync, so
       there the interval is the only thing that picks up a rotated secret. */ -}}
{{- $refreshInterval := dig "global" "externalSecrets" "refreshInterval" (ternary "1h" "10000h" (eq (include "common.deployTool" .) "argocd")) $values }}
{{- if $secrets }}
{{- range $name, $val := $secrets }}
{{- if kindIs "invalid" $val }}{{ continue }}{{- end }}
---
apiVersion: {{ $esoApiVersion }}
kind: ExternalSecret
metadata:
  name: {{ $name }}
  labels: {{ include "common.labels" $labelCtx | nindent 4 }}
  {{- $defaults := include "secrets.annotations.default" (dict "env" $env "Values" $.Values "Release" $.Release) | trim }}
  {{- /* Chart-wide global.annotations, the defaults above, and the resource's own
         annotations merge into one map via common.metadata.annotations, so a consumer
         can override a default key or add its own (e.g. argocd.argoproj.io/sync-wave)
         without producing a duplicate mapping key. Same precedence as workload
         annotations. */ -}}
  {{- $ann := include "common.metadata.annotations" (dict "root" $ "defaults" $defaults "annotations" (dig "annotations" dict $val)) | trim }}
  {{- if $ann }}
  annotations:
    {{- $ann | nindent 4 }}
  {{- end }}
spec:
  refreshInterval: {{ dig "refreshInterval" $refreshInterval $val | quote }}
  secretStoreRef:
    name: {{ required (printf "secrets.%s.secretStore (or global.secretStore) is required for ExternalSecret" $name) (coalesce (dig "secretStore" "" $val) $globalStore) }}
    {{- $kind := dig "secretStoreKind" "ClusterSecretStore" $val }}
    {{- if not (has $kind (list "ClusterSecretStore" "SecretStore")) }}
    {{ fail (printf "invalid secretStoreKind %q for component %s (secret %s); must be ClusterSecretStore or SecretStore" $kind $cmp $name) }}
    {{- end }}
    kind: {{ $kind }}
  target:
    name: {{ default $name $val.secretName }}
    creationPolicy: {{ default "Owner" $val.creationPolicy }}
    {{- with $val.deletionPolicy }}
    deletionPolicy: {{ . }}
    {{- end }}
    {{- $template := default dict $val.template }}
    {{- with (include "secrets.external.generated" $val | trim) }}
    {{- $generated := fromYaml . }}
    {{- if not (hasKey $generated "template") }}
    {{- fail (printf "secrets.%s.generated does not render to valid YAML: %v" $name $generated.Error) }}
    {{- end }}
    {{- $template = mergeOverwrite $generated.template (deepCopy $template) }}
    {{- end }}
    {{- with $template }}
    template: {{ toYaml . | nindent 6 }}
    {{- end }}
  {{- with $val.dataFrom }}
  dataFrom: {{ toYaml . | nindent 4 }}
  {{- end }}
  {{- /* `data:` is emitted only with entries under it: a dataFrom-only
         ExternalSecret would otherwise render `data: null`. */ -}}
  {{- if and $val.secretKey (not (or $val.properties $val.includes $val.dataFrom $val.generated $val.template)) }}
  {{- fail (printf "secrets.%s: set `properties` to pick fields of secretKey %q, or use `dataFrom: [{extract: {key: ...}}]` to take all of them" $name $val.secretKey) }}
  {{- end }}
  {{- $data := include "secrets.generate" (dict "key" $val.secretKey "values" $val.properties) | trimPrefix "\n" }}
  {{- range $inc := $val.includes }}
  {{- $envSecrets := include (printf "secrets.dict.%s" $inc) $ | default "" | trim }}
  {{- if contains "key:" $envSecrets }}
  {{- $secretData := fromYaml $envSecrets }}
  {{- if and $secretData (hasKey $secretData "key") (hasKey $secretData "values") }}
  {{- $data = printf "%s\n%s" $data (include "secrets.generate" $secretData | trimPrefix "\n") }}
  {{- end }}
  {{- end }}
  {{- end }}
  {{- if trim $data }}
  data:
    {{- $data | trimPrefix "\n" | nindent 4 }}
  {{- end }}
{{- end }}
{{- end }}
{{- end }}
