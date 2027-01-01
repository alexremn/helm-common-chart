# Values reference

High-level catalog of values consumed by `common` templates, grouped by concern. For the authoritative schema (types, required fields, enums) see [`values.schema.json`](../values.schema.json). For working examples per feature see [`examples/`](../examples/).

The library does not ship its own values — your application chart's values are passed through. A typical top-level structure:

```yaml
name: <release-name>
environment: <env>
global: { ... }
app:
  replicas: 1
  image: { ... }
  ...
```

The `app` (or arbitrary component name) sub-key contains workload + container + pod + scaling + networking config. Multiple components may coexist (e.g. `app`, `worker`, `cron`).

A key without a value (`annotations:`) counts as unset, and a named entry without a value (`sidecars: {logger: }`, an entry of `configs`, `secrets`, `networkPolicies`, ...) is left out, so an environment's values file can remove what the base file declares (2.11.1). That does not go for `jobs`, `cronjobs`, `scaledJobs` and workloads: an empty job is a job with defaults, and `enabled: false` is what leaves one out of `chart.all`. Entries whose value would reach the cluster as text, such as `env` and ConfigMap data, still fail the render when null.

An empty item in a list (a stray `-`) fails the render with a message that names the list (2.11.2): `volumes`, `topologySpreadConstraints`, `sidecars`, `initContainers`, `envFrom`, `ingress` with its domains and paths, `httpRoute` rules and filters, `scaling.triggers`, `capabilities.drop`, and the rules, peers and ports of network policies. In a network policy rule an empty `from:`, `to:`, `ports:` or `port:` fails as well, because Kubernetes reads it as "allow all"; leave the key out to mean that. The same goes for an empty `podSelector:` (in a peer or in `networkPolicies`), `matchLabels:`, `matchExpressions:` and `ipBlock.except:`, and for an empty string in ingress `domains` (2.11.4). A network policy rule takes only `ports:` and `from:` (ingress) or `to:` (egress); any other key, such as a typo or a rule without its `-`, fails the render, and so does a port entry without `port:` that has any key but `protocol:` (2.11.5) or an empty `protocol:` (2.11.9). The policy itself takes only the keys listed under `<cmp>.networkPolicy`, and an entry of `networkPolicies` the Kubernetes spec keys, `labels` and `annotations`; any other key fails the render (2.11.6). So do an unknown key in a port entry, a peer, its selectors or `ipBlock`, or the `podSelector` of a `networkPolicies` entry, rules for a direction that `policyTypes` leaves out (unless one of them allows all), and a block name in the wrong place or case: `networkpolicy:` or `networkPolicies:` under a component, or a top-level `networkpolicies:` (2.11.7). `ingress:` or `egress:` with a value that is not a list or map of rules, such as `egress: false`, and a `policyTypes:` that is not a list fail as well, and so does an entry of `networkPolicies` that is not a map or has the name of a component with its own policy (2.11.8). `{}`, `from: []`, `to: []` and `ports: []` allow all, as in Kubernetes.

## Rendering the whole chart

`{{ include "chart.all" . }}` renders everything the values declare (2.11.0), so a chart needs one template:

- a top-level component with a `workloadKind` (`Deployment`, `StatefulSet`, `DaemonSet`) becomes that workload, plus the objects its values ask for: Service (with `ports`), PVC, ConfigMap, HPA, VPA, ScaledObject, PDB, Ingress, HTTPRoute, monitors, ServiceAccount, RBAC, NetworkPolicy. A StatefulSet also gets its headless Service, unless `serviceName` names another;
- every entry of `jobs`, `cronjobs` and `scaledJobs`;
- the shared maps (`configs`, `secrets`, `nativeSecrets`, `prometheusRules`, `priorityClasses`, `triggerAuthentications`, `networkPolicies`, `rbac`), once, labelled as component `shared`.

`enabled: false` on a component leaves all of it out. A top-level map without a `workloadKind` is not rendered. Write component keys with `_` rather than `-`: values are read from that form, so `web-api` fails the render, also next to a `web_api` (2.11.10). Two workloads, or two entries of `jobs`, `cronjobs` or `scaledJobs`, that get the same name, such as `web_api` and `web.api`, fail it as well, and so does a job whose ServiceAccount, Role or other identity object would render a second time under the name of another component's (2.11.11). When a job has the name of another component, `serviceAccount`, `rbac` and `networkPolicy` are read from the first of the two. The policy covers the pods of both. The job runs as the ServiceAccount only if it declares the same block; a different one fails the render. Do not call other `chart.*` entrypoints next to it: their objects would be rendered twice. See [`examples/values.all.yaml`](../examples/values.all.yaml).

## Workload

Keys: `replicas`, `image`, `command`, `args`, `env`, `envFrom`, `revisionHistoryLimit`, `minReadySeconds`; for a Deployment also `strategyType`, `strategyMaxUnavailable`, `strategyMaxSurge`, `progressDeadlineSeconds`; for a StatefulSet or DaemonSet `updateStrategy`.

The kind of workload follows from the template your chart includes (`chart.deployment`, `chart.statefulset`, `chart.daemonset`, `chart.job`, `chart.cronjob`, `chart.scaledjob`), or, with [`chart.all`](#rendering-the-whole-chart), from `workloadKind`. `env` is a map (`NAME: value` or `NAME: {valueFrom: ...}`) or a Kubernetes-style list. A StatefulSet `updateStrategy` is a type name or the full map (e.g. with `rollingUpdate.partition`); a DaemonSet takes the map only. `image.repository` + `image.tag` are the most common required keys.

- **DaemonSet:** `revisionHistoryLimit`, `updateStrategy`, `minReadySeconds` are read from the flat `<cmp>.*` keys (symmetric with Deployment/StatefulSet); the legacy `<cmp>.daemonSet.*` sub-map is honored as a fallback when the flat key is unset.

**CronJob default `concurrencyPolicy: Forbid`** — overrides the Kubernetes default `Allow`. Forbid is the safer choice for single-instance pipelines (no overlapping runs if a previous invocation is still going) and matches how most chart consumers use cron-style batch jobs. If your cron is parallel-safe and you want overlapping runs, set `concurrencyPolicy: Allow` per CronJob.

**CronJob names are cut to 52 characters**, the Kubernetes limit (it appends 11 to name each Job).

**Job default `backoffLimit: 0`** — overrides the Kubernetes default `6`. Jobs do not retry on failure by default; set `backoffLimit` explicitly per Job if you want retry-on-pod-failure semantics.

**Deployment default `minReadySeconds: 10`** — overrides the Kubernetes default `0`. Adds a 10-second readiness debounce to rollouts. StatefulSet and DaemonSet keep the Kubernetes default of `0`. Set `minReadySeconds: 0` to drop the debounce (honoured since 2.8.3; earlier versions rendered `10`), or set `global.deployment.minReadySeconds` to change the fallback for every Deployment in the chart (a per-component value still wins). See [Global knobs](#global-knobs).

**Kubernetes version floor for opt-in batch fields.** On clusters older than a field's support floor the apiserver silently drops it (the chart declares `kubeVersion: ">=1.24-0"`, so it does not enforce these): CronJob `timeZone` needs **k8s ≥1.27** (GA; alpha 1.25 — UTC is used below that), and Job/CronJob `podFailurePolicy` needs **k8s ≥1.26** (beta). Set these only on clusters at or above those versions.

See: [`examples/values.generic.yaml`](../examples/values.generic.yaml), [`examples/values.daemonset.yaml`](../examples/values.daemonset.yaml).

## Container

Keys under each component: `resources` (requests/limits), `probes`, `lifecycle`, `securityContext`, `ports`.

**Image layering (2.11.0).** A component image map without a `repository`, such as `image: {tag: "2.0"}`, is layered over a map-form `global.image`. `global.imageRegistry` goes in front of a component's map-form image that sets no `registry` and whose repository does not start with a registry host. Images of sidecars and init containers are strings and are left alone.

**`extraContainerConfig` / `extraPodConfig`** take fields this chart has no key for. A key the chart already renders fails the render (2.11.0): the later copy used to replace the chart's, for example a whole `securityContext`. They are emitted as written: `extraPodConfig.initContainers` gets none of the [security posture](#security-posture), so declare init containers under `initContainers`.

**Component keys use `_`.** The component `web-api` is read from the key `web_api`. Values that only have `web-api` fail the render (2.11.0); they were ignored.

Per-container settings. `ports` accepts a map of name → port (e.g. `http: 8080`) and is reused for Service + ServiceMonitor wiring.

### Probes

The library renders `livenessProbe`, `readinessProbe`, and (optionally) `startupProbe` per container from a single `<cmp>.probes` block. Each field is resolved per-phase with this chain (lowest to highest priority):

```
profile default  →  global.probe.<field>  →  <cmp>.probes.<field>  →  <cmp>.probes.<phase>.<field>
```

The probe transport is selected by `type` (a flat keyword, **not** a `httpGet`/`tcpSocket`/`exec` sub-map):

| `type` | Required fields | Rendered Kubernetes shape |
|--------|-----------------|---------------------------|
| `http` (default for built-in profiles) | `path`, `port` | `httpGet: { path, port, httpHeaders? }` |
| `tcp` | `port` | `tcpSocket: { port }` |
| `exec` | `command` (list of strings) | `exec: { command }` |
| `grpc` | `port`, optional `service` | `grpc: { port, service? }` |

Unknown `type` values fail the render with `common.probe: unknown probe type ...`.

Per-component / per-phase keys:

| Path | Type | Default | Notes |
|------|------|---------|-------|
| `<cmp>.probes.enabled` | bool | `true` | `false` (or shorthand `<cmp>.probes: false`) disables all three phases. |
| `<cmp>.probes.<phase>` | map\|bool | unset | `false` (or `<phase>.enabled: false`) disables that phase only (2.11.0). |
| `<cmp>.probes.<phase>.type` | string | profile default | One of `http`, `tcp`, `exec`, `grpc`. |
| `<cmp>.probes.<phase>.path` | string | profile default | HTTP probe path (`type: http`). |
| `<cmp>.probes.<phase>.port` | string\|int | profile default (`http`) | Port name or number. Used by `http`, `tcp`, `grpc`. A name that is not in `ports` fails the render (2.11.0): the pod would never become Ready. |
| `<cmp>.probes.<phase>.scheme` / `.host` | string | unset | For `type: http` (2.11.0). |
| `<cmp>.probes.<phase>.command` | list | profile default (`[]`) | Exec probe argv (`type: exec`). |
| `<cmp>.probes.<phase>.httpHeaders` | list | unset | Extra HTTP headers for `type: http`. |
| `<cmp>.probes.<phase>.service` | string | unset | gRPC service name for `type: grpc`. |
| `<cmp>.probes.<phase>.initialDelaySeconds` | int | profile default (`0`) | |
| `<cmp>.probes.<phase>.periodSeconds` | int | profile default (`10`) | |
| `<cmp>.probes.<phase>.timeoutSeconds` | int | profile default (varies) | |
| `<cmp>.probes.<phase>.failureThreshold` | int | profile default (varies) | |
| `<cmp>.probes.<phase>.successThreshold` | int | unset | Only emitted when set. The shared form applies to readiness only, where Kubernetes accepts a value above 1. |
| `<cmp>.probes.<phase>.terminationGracePeriodSeconds` | int | unset | Only emitted when set. The shared form does not apply to readiness, where Kubernetes rejects it. |

`<phase>` is one of `liveness`, `readiness`, `startup`. `startup` is only rendered when `<cmp>.probes.startup` is explicitly set; `liveness` and `readiness` are always rendered (unless disabled).

`<cmp>.probes.<field>` (without a phase) sets a shared override that applies to all three phases. `.Values.global.probe.<field>` sets a chart-wide override below the per-component value. Resolution uses `dig` so falsy-but-valid values (`0`, `[]`) are honored.

Profile defaults (probe `type`, `path`, `port`, thresholds) live in `templates/common/_profile.tpl` under `common.profile.defaults`. See [Profiles](#profiles).

## Pod

Keys: `securityContext.pod`, `nodeSelector`, `affinity`, `tolerations`, `topologySpreadConstraints`, `priorityClassName`, `serviceAccount.name`, `hostNetwork`, `hostPID`, `hostIPC`, `dnsPolicy`, `dnsConfig`, `runtimeClassName`, `schedulerName`, `terminationGracePeriod` (seconds, default `30`).

Pod-level scheduling and isolation. The pod `securityContext` is layered over the chart-wide `global.security` posture (see [Security posture](#security-posture)), not applied by the runtime profile. A `topologySpreadConstraints` entry without a `labelSelector` gets the component's selector labels (2.11.0); without one it matched no pods and spread nothing. Affinity helpers in `templates/common/_affinities.tpl` provide presets for common topologies. Sidecars and init containers inherit `securityContext.container` without its privileges: `privileged`, `allowPrivilegeEscalation: true`, added capabilities, an unmasked `procMount`, an `Unconfined` seccomp or AppArmor profile, and an unconfined SELinux type. One that needs them sets its own `securityContext` (2.11.0). User, group and filesystem settings are inherited as they are, `runAsUser: 0` included. `hostNetwork`, `hostPID`, and `hostIPC` share the host's namespaces and are a privilege-escalation surface — they are off unless explicitly set, and only emitted when the key is present.

## Volumes & Storage

Keys: `volumes`, `volumeMounts`, `persistence`.

`persistence` describes a PVC the chart creates (`chart.pvc`) and mounts: a map for one volume, a list for several. In the map form `name` may be left out if `claimName` is set. With a `size` and neither, a Deployment or DaemonSet fails to render (2.10.0): the pod would claim `data` while `chart.pvc` creates a PVC named after the component. `claimName` mounts a PVC of another name. `storageClass: "-"` renders `storageClassName: ""` (no dynamic provisioning); an empty or unset `storageClass` leaves the choice to the cluster default.

A `volumes` entry has a `name`, a `type`, and that type's keys. An unknown `type` fails the render (2.10.0). An entry without a `type` that has a Kubernetes volume source is emitted as written (2.11.0), which covers the kinds not listed here: `{name: token, projected: {sources: [...]}}`.

| `type` | Keys |
|---|---|
| `pvc` (default) | `claimName` (default: `name`) |
| `secret` | `secretName`, `items`, `optional`, `defaultMode` |
| `config` | `configMapName`, `items`, `optional`, `defaultMode` |
| `emptyDir` | `medium`, `sizeLimit` |
| `hostPath` | `hostPath`, `hostPathType` |
| `csi` | `csiDriver`, `readOnly`, `fsType`, `volumeAttributes` |

`volumeMounts` entries also take `subPathExpr`, `mountPropagation` and `recursiveReadOnly` (2.11.0).

See: PVC behavior is exercised in profile and statefulset variants.

## Networking

Keys: `service`, `ingress`, `httpRoute`, `agentgatewayPolicies`, `networkPolicy`.

The Service exposes the component's `ports`; `service` holds its other settings (`type`, `annotations`, `nodePorts`, `trafficDistribution` (k8s ≥1.31), `loadBalancerClass`, `extraServices`, ...). `service`, `httpRoute`, each `httpRoutes` entry, `hpa`, `vpa`, `scaling` and `pdb` take `enabled: false` to leave the object out (2.11.0). An extra Service inherits none of these settings, so an extra LoadBalancer needs its own `loadBalancerSourceRanges`. It carries the label `helm-common-chart/extra-service: <name>`. `ingress` is a list of entries, or a map of name to entry, each with `className`, `annotations`, `domains` (hosts, or `{host, paths}`) and `tls` (`true`, or `{secretName, hosts}`). `networkPolicy.ingress[]` / `egress[]` are Kubernetes rules, except that a port may be given by its name in `ports`.

**`httpRoute` — Gateway API (`chart.httproute`).** The forward-looking complement to `ingress` for clusters running Gateway API (GA since k8s 1.31). Renders a `gateway.networking.k8s.io/v1` HTTPRoute. Shape:

```yaml
<cmp>:
  httpRoute:
    parentRefs:                 # required — the Gateway(s) to attach to
      - name: external-gateway
        namespace: gateway-system
        sectionName: https
    hostnames: [app.example.com]
    port: 8080                  # default backend port (else ports.http, or 80 if exposed)
    rules:
      - matches:
          - path: { type: PathPrefix, value: /api }
        # backendRefs omitted -> defaults to the component's own Service + port
      - backendRefs:            # or specify explicitly (weights, cross-service, ...)
          - { name: web, port: 8080, weight: 100 }
```

Gated on the `httpRoute` key, so existing consumers are unaffected. With no `rules`, a single catch-all rule routes to the component Service. A rule's `name` is passed through, so a policy can target that one rule by `sectionName`; so is any other rule field (`retry`, `sessionPersistence`, ...) (2.11.0). A component whose `ports` has neither `http` nor a port exposed as 80 needs `httpRoute.port`, or a `port` on each rule without `backendRefs` (2.11.0); the route used to point at port 80, which the Service did not have.

**`agentgatewayPolicies` — agentgateway (`chart.agentgatewaypolicy`).** For clusters whose Gateway API implementation is [agentgateway](https://agentgateway.dev): what a route takes from a policy rather than from the HTTPRoute itself (CORS, basic auth, a direct response, ...). Renders one `agentgateway.dev/v1alpha1` AgentgatewayPolicy per entry, named `<cmp>-<key>`. An entry is the policy spec as is, plus optional `annotations`:

```yaml
<cmp>:
  httpRoute:
    parentRefs: [{ name: external-gateway, namespace: gateway-system }]
    hostnames: [app.example.com]
    rules:
      - name: internal            # a named rule, for the second policy
        matches:
          - path: { type: PathPrefix, value: /internal }
      - matches:
          - path: { type: PathPrefix, value: / }
  agentgatewayPolicies:
    cors:                         # no targetRefs -> every HTTPRoute of the component
      traffic:
        cors:
          allowOrigins: ["https://*.example.com"]
          allowMethods: [GET, POST, OPTIONS]
    deny-internal:                # targetRefs / targetSelectors are kept as given
      targetRefs:
        - { group: gateway.networking.k8s.io, kind: HTTPRoute, name: web, sectionName: internal }
      traffic:
        directResponse: { status: 404 }
```

Without `targetRefs` or `targetSelectors` an entry targets every HTTPRoute `chart.httproute` renders for the component (`httpRoute` and each `httpRoutes` entry); on a component without a route that is a render error. An empty entry (`null` or `{}`) renders nothing. Keys become part of the object name, so keep them lowercase and distinct once `_` reads as `-`. Gated on the `agentgatewayPolicies` key.

See: [`examples/values.agentgatewaypolicy.yaml`](../examples/values.agentgatewaypolicy.yaml), [`examples/values.networkpolicy.yaml`](../examples/values.networkpolicy.yaml).

### `<cmp>.networkPolicy`

| Path | Type | Default | Notes |
|------|------|---------|-------|
| `<cmp>.networkPolicy.enabled` | bool | `true` | A non-empty `networkPolicy` map renders the policy; `false` turns it off. |
| `<cmp>.networkPolicy.policyTypes` | list | `[Ingress]`, plus `Egress` when `egress` has rules | Standard k8s `policyTypes`. |
| `<cmp>.networkPolicy.ingress` | list | `[]` | Standard k8s ingress rules. |
| `<cmp>.networkPolicy.egress` | list | unset | Standard k8s egress rules. They restrict egress to what they list, so most need a DNS rule too. An empty list denies all egress when `policyTypes` includes `Egress`. |
| `<cmp>.networkPolicy.annotations` | map | `{}` | Extra metadata annotations. |

**Security note:** Without `egress` rules, egress is unrestricted (matches the
Kubernetes default). `egress` rules take effect on their own since 2.11.0;
before, they were ignored unless `policyTypes` listed `Egress`. To deny all
egress, set `policyTypes: [Ingress, Egress]` without rules. v3.0 will flip the
default to `[Ingress, Egress]` with a deny-all default.

## Autoscaling & Disruption

Keys: `hpa`, `vpa`, `scaling`, `pdb`.

- `hpa` — standard HorizontalPodAutoscaler with metrics shorthand
- `vpa` — VerticalPodAutoscaler (requires VPA operator in cluster)
- `scaling` — KEDA `ScaledObject` for event-driven autoscaling; pair with top-level `triggerAuthentications` for secret-backed triggers. `pausedReplicaCount` pauses it at that count, including `0`. See [KEDA triggers](#keda-triggers-and-fallback)
- `pdb` — PodDisruptionBudget

**`hpa.kind` / `hpa.apiVersion` — scaleTargetRef contract.**
`chart.hpa` takes `scaleTargetRef.kind` from `<component>.hpa.kind`, else `<component>.workloadKind` (2.11.0), else `Deployment`; `scaleTargetRef.apiVersion` defaults to `apps/v1`. A StatefulSet **must** set one of the two. `vpa.targetRef.kind` and `scaling.kind` default the same way. Allowed values: `Deployment`, `StatefulSet`, `ReplicaSet`. Any other value fails fast at render time with a clear message. Override `hpa.apiVersion` only when targeting a CRD or a non-`apps/v1` resource. Example:

```yaml
stateful:
  hpa:
    kind: StatefulSet        # or `workloadKind: StatefulSet` on the component
    minReplicas: 2
    maxReplicas: 10
    metrics: [...]
```

`hpa` and `scaling` (KEDA ScaledObject) are mutually exclusive on the same component — `chart.hpa` fails fast if both are set.

### KEDA triggers and fallback

A trigger is a `type` plus the options of that KEDA scaler, written flat or under `metadata`; every option is passed on as a string, so any scaler works (2.11.0). `authenticationRef`, `name`, `metricType` and `useCachedMetrics` stay fields of the trigger.

> **Metadata is not secret.** Everyone who may read the ScaledObject sees it, and so does your Git history. Put passwords, tokens and connection strings in a Secret and reference it through `triggerAuthentications` + `authenticationRef`, or through the `*FromEnv` options.

The chart adds a few defaults and aliases:

| `type` | Added by the chart |
|---|---|
| `cron` | `timezone` defaults to `Etc/UTC`; `stop` is an alias of `end`; `start` and `end` are required |
| `prometheus` | `serverAddress` defaults to `global.prometheusEndpoint`; `query` goes through `tpl` |
| `redis` | `addressFromEnv`, `usernameFromEnv` and `passwordFromEnv` default to `REDIS_HOST`, `REDIS_USERNAME` and `REDIS_PASSWORD`; `enableTLS` defaults to `"true"`; `hostEnv`, `usernameEnv`, `passwordEnv` are aliases |

`scaling.fallback` is the replica count KEDA holds while a trigger fails: a number, or KEDA's map (`replicas`, `failureThreshold`, `behavior`). Since 2.11.0 no fallback is rendered unless you set `fallback` or `failureThreshold`. It used to default to 1 replica, which scaled a busy workload down to 1 when its metrics source went away. KEDA rejects a fallback when every trigger is `cpu` or `memory`, so there it is left out.

### ScaledJob

`scaledJobs.<name>` renders a KEDA `ScaledJob` (`chart.scaledjob`, 2.11.0): one Job per unit of work, for work a scale-down must not interrupt. It takes the pod and Job keys of `jobs` plus `scaling` (`triggers`, `min`, `max` (default `1`), `pollingInterval`, `scalingStrategy`, `rollout`, `envSourceContainerName`, `annotations`), `successfulJobsHistoryLimit` and `failedJobsHistoryLimit`. The Job keys `suspend`, `selector` and `manualSelector` have no meaning here and are not read. To pause it, set `scaling.annotations: {autoscaling.keda.sh/paused: "true"}`. See [`examples/values.scaledjob.yaml`](../examples/values.scaledjob.yaml).

**`pdb.unhealthyPodEvictionPolicy` requires k8s ≥1.27.** The field is alpha (off) in 1.26 and absent in 1.24/1.25; on the chart's declared `>=1.24-0` floor the apiserver silently prunes it below 1.27, so the requested eviction policy is not enforced. Set it only on clusters at or above 1.27.

See: [`examples/values.hpa.yaml`](../examples/values.hpa.yaml), [`examples/values.vpa.yaml`](../examples/values.vpa.yaml).

## Observability

Keys: `serviceMonitor`, `podMonitor` per component; `prometheusRules` at the top level.

Prometheus Operator CRDs. ServiceMonitor scrapes endpoints exposed by your Service; PodMonitor scrapes pods directly; PrometheusRule defines alerting/recording rules. A `release` label set on the resource itself wins over `global.monitoring.releaseLabel`. All Services of a component share its labels, so a pod behind a headless or extra Service is scraped once per Service; `serviceMonitor.service: main` or `headless` picks one (2.11.0).

See: [`examples/values.servicemonitor.yaml`](../examples/values.servicemonitor.yaml), [`examples/values.prometheusrule.yaml`](../examples/values.prometheusrule.yaml).

## Config & Secrets

Top-level keys: `configs`, `nativeSecrets`, `secrets`. Per component: `configmap`, `envFrom`.

- `configs` — map of ConfigMap name to `data`, `fromFiles`, `binaryFromFiles`
- `<cmp>.configmap` — the component's own ConfigMaps: `data` (only when `configs` is not used) and `binaryData`. `data` is layered over the `config.dict.<env>` template of your chart, and that over `config.dict.common`; each key is emitted once (2.10.2). An environment without a `config.dict.<env>` template adds nothing.
- `nativeSecrets` — map of Secret name to `type`, `stringData`, `data`
- `secrets` — map of `ExternalSecret` name to its remote reference (requires External Secrets Operator)
- `envFrom` — ConfigMaps and Secrets projected into container env, see [below](#envfrom-shape-and-rails-profile-phantom-defaults)

A `null` value under `configs.<name>.data` (2.8.0), `<cmp>.env` or `nativeSecrets.<name>.stringData` (both 2.9.1) fails the render; Helm keeps nulls that arrive from a values file or `--set`, and the alternative was shipping the literal `"<nil>"`. Use `""` for an empty value.

**ConfigMaps from files.** `configs.<name>.fromFiles` and `binaryFromFiles` take globs relative to your chart and add each match under its base name. A glob that matches nothing fails the render (2.11.0). They read `.Files`, which the usual include dict does not carry, so pass it to `chart.configmap` and to every workload that checksums its config:

```yaml
{{ include "chart.configmap" (dict "Values" .Values "Release" .Release "Chart" .Chart "Files" .Files "cmp" "web") }}
{{ include "chart.deployment" (dict "Values" .Values "Release" .Release "Chart" .Chart "Files" .Files "cmp" "web") }}
```

**Templating env values & Secret `stringData` (`tpl` opt-out).** By default, `<cmp>.env` values and native Secret `stringData` are rendered through Helm's `tpl` so consumers can interpolate (e.g. `"{{ .Release.Namespace }}"`). In multi-tenant setups where values come from untrusted sources, disable this to emit values verbatim:

- `global.tpl.envValues: false` — chart-wide opt-out.
- `<cmp>.envRaw: true` — per-component opt-out (also honored on native Secret entries as `<secret>.envRaw: true`).

When disabled, `{{ ... }}` in a value is emitted literally (no evaluation, no injection surface).

**Roll pods on config change (`checksum/config`).** Kubernetes does not restart pods when a mounted ConfigMap/Secret changes — the pod template is byte-identical across the upgrade. Opt in to a `checksum/config` pod annotation (a sha256 of the component's rendered ConfigMap / binary ConfigMap / native Secret) so config changes roll Deployment/StatefulSet/DaemonSet pods automatically:

- `global.checksumAnnotations: true` — chart-wide.
- `<cmp>.rollOnConfigChange: true` — per-component.

Default is dialect-dependent: `false` under `generic`/`werf` (rendered output
is unchanged unless opted in), `true` under `deployTool: argocd` — there is
no `helm upgrade` event under ArgoCD, so this hash is the only config-driven
rollout trigger. See [Deploy-tool dialect](#deploy-tool-dialect). The hash is
computed from in-chart rendered manifests, so it is deterministic and offline.

### ExternalSecret `properties`: list or map

`secrets.<name>.properties` selects which fields to pull from the remote secret
at `secrets.<name>.secretKey`. It takes either shape:

```yaml
secrets:
  # list — the remote field name is also the key written into the Secret
  app-db:
    secretKey: secret/data/app/db
    properties:
      - DB_USERNAME
      - DB_PASSWORD

  # map — <secretKey>: <remoteProperty>
  app-pki:
    secretKey: secret/data/app/pki
    properties:
      CA_CERT: ca-certificate
      CA_PRIVATE_KEY: ca-private-key
```

Use the map form when the field names in the store differ from the env vars the
workload reads — common with Vault paths that use kebab-case fields. Without it
you would have to reshape the Secret with a `template` block, or wire each key
through `<cmp>.env[].valueFrom.secretKeyRef`.

Map keys render in sorted order, so output is byte-stable.

`secretKey` alone does not say which fields to take, so without `properties`,
`includes`, `dataFrom`, `generated` or `template` the render fails (2.10.2). To take all of them, use
`dataFrom: [{extract: {key: <path>}}]`.

A secret spanning **several** remote paths cannot be expressed with
`properties` (one `secretKey` per entry) — use `dataFrom` with one `extract` per
path, plus a `template` block if you also need to rename.

### `envFrom` shape and rails-profile phantom defaults

`envFrom` is **not** a flat list of Kubernetes `envFrom` entries. It is a structured map with two keys:

```yaml
<cmp>:
  envFrom:
    configs:                 # rendered as configMapRef entries
      - my-config            # bare string -> { configMapRef: { name: my-config } }
      - name: opt-config     # map form lets you set optional
        optional: true
    secrets:                 # rendered as secretRef entries
      - my-secret
      - name: opt-secret
        optional: false
```

`.Values.global.envFrom.{configs,secrets}` works the same way and is emitted before component-specific entries.

**Rails profile injects phantom defaults.** When the resolved profile (per [Profile resolution](#profile-resolution)) is `rails` and `.global.envFrom` is set (the helper only activates when `global.envFrom` exists), the rendered pod spec gets two implicit entries — one ConfigMap, one Secret — if you do not supply your own:

```yaml
envFrom:
  - configMapRef:
      name: config
      optional: true
  - secretRef:
      name: secrets
      optional: true
```

The hardcoded names (`config`, `secrets`) come from the rails profile's `envFrom.defaultConfigName` / `defaultSecretName` (see `templates/common/_profile.tpl`). `optional: true` means the workload starts even if those ConfigMap/Secret objects are absent — preserving v1.3.1 behavior.

**Opting out:** supply explicit empty lists at the global level:

```yaml
global:
  envFrom:
    configs: []
    secrets: []
```

Both `global` and per-component lists are appended to the rendered `envFrom` (not merged), so a custom list at `global.envFrom.configs` replaces the phantom default. Generic / python / go profiles have empty `defaultConfigName` and `defaultSecretName`, so no phantom defaults are emitted under those profiles.

### Per-component selector labels

`<cmp>.selectorLabels` is the per-component form of
[`global.selectorLabels`](#global-knobs). Both land in `common.labels` **and**
in every generated selector; the component map is merged over the chart-wide
one, so the component wins on a clash.

```yaml
global:
  compat:
    instanceInSelector: false     # selectors here predate the instance label
  selectorLabels:
    app.kubernetes.io/part-of: fallback

web_general:
  selectorLabels:
    app.kubernetes.io/component: general    # overrides the component key
    app.kubernetes.io/part-of: web          # overrides the chart-wide value
```

renders, for the component `web_general`:

```yaml
metadata:
  name: web-general
  labels:
    app.kubernetes.io/name: my-app
    app.kubernetes.io/component: "general"
    ...
    app.kubernetes.io/part-of: "web"
spec:
  selector:
    matchLabels:
      app.kubernetes.io/name: my-app
      app.kubernetes.io/component: "general"
      app.kubernetes.io/part-of: "web"
```

The pod template labels are produced by the same helper, so they always stay
consistent with the selector.

**What this is for.** `spec.selector` is immutable. A chart being migrated onto
this library has to reproduce whatever selector its live workloads already
carry, byte for byte, or every apply fails with `field is immutable`. The
chart-wide map cannot do that when the grouping varies per component — one app
with `part-of: web` on ten Deployments and `part-of: sidekiq` on twenty, each
with a `component` label that is the *leaf* name rather than the component key.
That is the supported use: reproducing an existing selector, not changing one.

**Lookup order.** The component's map is read from the first of these that is a
map, where `<key>` is the component name with dashes swapped for underscores:

| | |
|---|---|
| `.Values.<key>.selectorLabels` | Deployment / StatefulSet / DaemonSet / Service / PDB / PodMonitor / … |
| `.Values.cronjobs.<key>.selectorLabels` | CronJob |
| `.Values.jobs.<key>.selectorLabels` | Job |
| `.Values.scaledJobs.<key>.selectorLabels` | ScaledJob |

Each step is guarded on the node actually being a map, so a component name that
collides with an unrelated scalar or list value resolves to "no labels" instead
of failing the render.

**Precedence.** `selectorLabels` beats `extraLabels` on the same key. It has to:
the value is written into `spec.selector` as well as the metadata, and a
selector that disagrees with the pod-template labels it is meant to match
produces a Deployment that can never find its own pods.

> **New installs only.** Adding, removing or changing any of these keys on a
> live workload changes an immutable field. The migration is
> `kubectl delete deploy <name> --cascade=orphan` followed by `helm upgrade`,
> or a blue/green colour switch.


## Ingress

Keys: `<cmp>.ingress` (map or list form), `<cmp>.ingress.<entry>.className`,
`global.ingress.className`, `global.ingress.annotations`.

### IngressClass resolution

`spec.ingressClassName` is set from, in priority order:

```
<cmp>.ingress.<entry>.className  ->  global.ingress.className
```

The legacy `kubernetes.io/ingress.class` **annotation is NOT auto-translated**
into `spec.ingressClassName`. If you set it under `annotations:` it is passed
through verbatim as an annotation (for controllers that still read it), but it
will not populate `ingressClassName`. To target a class the modern way, set
`className` (per entry) or `global.ingress.className`. This is deliberate — the
annotation has been deprecated upstream since Kubernetes 1.18 and the chart does
not silently map between the two mechanisms.

## Monitoring

Keys: `<cmp>.serviceMonitor`, `<cmp>.podMonitor`, `prometheusRules`, `global.monitoring.releaseLabel`.

Per-component `serviceMonitor` / `podMonitor` render a Prometheus Operator
ServiceMonitor / PodMonitor; they are mutually exclusive per component (the
render fails fast if both are enabled).

### `namespaceSelector` scope

Both monitors default to scraping only the **release namespace**:

```yaml
namespaceSelector:
  matchNames:
    - <Release.Namespace>
```

To scrape across **all namespaces**, set an explicit empty selector — this is the
Prometheus Operator convention for cluster-wide discovery:

```yaml
web:
  serviceMonitor:
    enabled: true
    portName: metrics
    namespaceSelector: {}      # cluster-wide; overrides the release-namespace default
```

The same `namespaceSelector: {}` opt-in applies to `<cmp>.podMonitor`.

### Discovery label

Set `global.monitoring.releaseLabel` so kube-prometheus-stack's default
`release` selector matches these monitors. See [Global knobs](#global-knobs).

## RBAC

Keys: `serviceAccount`, `rbac.role`, `rbacCluster.clusterRole`; `rbac` at the top level.

Each component may declare its own ServiceAccount and bind to Roles/ClusterRoles. The binding goes to that ServiceAccount, and since 2.11.0 the pod runs as it: include `chart.serviceaccount` for every component with RBAC, or set `serviceAccount.name` to an existing one. Without either (`create: false` and no name) the render fails. Calling the Kubernetes API also needs `serviceAccount.automount: true`.

ClusterRoles are named `<app>-<cmp>`, so two releases of a chart in different namespaces share, and overwrite, one binding. `global.compat.namespacedClusterRoles: true` appends the namespace.

### ServiceAccount fields

| Path | Type | Default | Notes |
|------|------|---------|-------|
| `<cmp>.serviceAccount.create` | bool | `true` | Render the ServiceAccount object. `false` skips it. |
| `<cmp>.serviceAccount.enabled` | bool | `true` | Alias gate; `false` also skips creation. |
| `<cmp>.serviceAccount.name` | string | component name | SA name. With `create: false` it points at an externally-managed SA. |
| `<cmp>.serviceAccount.automount` | bool | `false` | **Single source of truth** for token mounting. Sets `automountServiceAccountToken` on **both** the ServiceAccount object and the pod spec, so it is effective whether the pod uses this SA or the namespace `default` SA. Default `false` = no token mounted (secure-by-default). |
| `<cmp>.serviceAccount.annotations` | map | `{}` | Annotations on the SA object. |
| `<cmp>.serviceAccount.imagePullSecrets` | list | unset | Secret names, or `{name: ...}` maps. |

`chart.serviceaccount`, `chart.rbac` and `chart.networkpolicy` also read a component declared under `cronjobs`, `jobs` (2.10.2) or `scaledJobs` (2.11.0). If the same name exists at the top level, that one wins. A `networkPolicy` that would be ignored for that reason fails the render, and so does one whose component gets the same name as another with a policy, such as `web` and a job `Web` (2.11.9). The values of a subchart do not count with `chart.all`, nor with the single entrypoints when its name has a dash.

**`serviceAccountName` guard.** The pod only pins a `serviceAccountName` the
cluster will actually have: when the SA is not created (`create: false` /
`enabled: false`) and no explicit `name` is given, the line is omitted and the
pod falls back to the namespace `default` SA instead of a dangling reference.

> **Upgrade note:** token automount is now governed solely by
> `serviceAccount.automount`. A pod-level `automountServiceAccountToken` set
> directly on a component is no longer read — move the value to
> `serviceAccount.automount`.

See: [`examples/values.rbac.yaml`](../examples/values.rbac.yaml).

## Profiles

Keys: `global.profile`, `<cmp>.profile`.

Language/runtime profile defaults (`generic`, `rails`, `python`, `go`). Applies opinionated defaults for probes, podMonitor relabelings, and envFrom phantoms. Override individual keys per component as usual.

**Security context is a separate axis** — profiles no longer carry a `securityContext`. See [Security posture](#security-posture).

See: [`examples/values.profile-go.yaml`](../examples/values.profile-go.yaml), [`examples/values.profile-python.yaml`](../examples/values.profile-python.yaml).

### Profile resolution

Profile is resolved per component using this chain:

```
<cmp>.profile  ->  global.profile  ->  "generic"
```

- `<cmp>.profile`: per-component override (v2.1+). Lets you mix profiles
  across components in a single chart (e.g., a generic-profile Python web
  pod alongside a rails-profile background worker).
- `global.profile`: chart-wide default. Backward-compatible with v2.0.
- Fallback default: `"generic"`.

Allowed values: `rails`, `python`, `go`, `generic`. Invalid values fail
loudly at render time (no silent fallback).

| Path | Type | Default | Notes |
|------|------|---------|-------|
| `global.profile` | string | `generic` | Chart-wide default. |
| `<cmp>.profile` | string | inherits `global.profile` | Per-component override (v2.1+). |

Example:

```yaml
global:
  profile: generic        # chart-wide default

web:
  # inherits global -> generic
  image: { repository: ghcr.io/example/api, tag: "1.0.0" }

worker:
  profile: rails          # per-component override
  image: { repository: ghcr.io/example/worker, tag: "1.0.0" }
```

See the `mixed-profiles` smoke fixture
([`tests/smoke/values-mixed-profiles.yaml`](../tests/smoke/values-mixed-profiles.yaml))
for a worked end-to-end example.

## Security posture

Key: `global.security`.

The pod/container `securityContext` defaults are a **separate axis** from the
runtime profile — any profile can run with any posture. Selected chart-wide via
`global.security`:

| Posture | Container hardening | Use when |
|---|---|---|
| `minimal` (**default**) | `allowPrivilegeEscalation: false`, `capabilities.drop: [ALL]`, pod-level `seccompProfile: RuntimeDefault` (`runAsNonRoot`/`readOnlyRootFilesystem` stay opt-in) | charts that write to disk or run as root |
| `generic` | `runAsNonRoot`, `allowPrivilegeEscalation: false`, `readOnlyRootFilesystem`, `capabilities.drop: [ALL]` | hardened workloads |

Both postures are overridable per-scope by `global.securityContext.<scope>` and
`<cmp>.securityContext.<scope>` (layered after the posture, last wins). An empty
`capabilities:` or `capabilities.drop:` keeps what it inherits, `add` included (2.11.2), and so does `drop: ""` (2.11.9). A `drop:` that is not a list, or has an entry in it that is not a name, fails the render (2.11.10, 2.11.11);
`drop: []` or `add: []` clears a list on purpose. An empty `allowPrivilegeEscalation:`
keeps what it inherits as well (2.11.3), and so do `readOnlyRootFilesystem:`, `runAsNonRoot:`,
`seccompProfile:` and `seccompType:` (2.11.4), `appArmorProfile:` and `supplementalGroupsPolicy:` (2.11.5), a weaker value set globally included. Kubernetes rejects `privileged: true` next to
`allowPrivilegeEscalation: false`, so a privileged container has to set it to `true`.

Allowed values: `minimal`, `generic`. Invalid values fail loudly at render time.

| Path | Type | Default | Notes |
|------|------|---------|-------|
| `global.security` | string | `minimal` | Chart-wide securityContext posture. |

```yaml
global:
  profile: rails        # runtime defaults (probes, envFrom, ...)
  security: generic     # hardened securityContext, independent of profile
```

> **Upgrade note:** before this split, the `generic`/`python`/`go` profiles
> enforced the hardened context by default and `rails` injected
> `runAsUser: 1000` / `runAsGroup: 3000`. Posture now defaults to `minimal`
> (no enforced hardening) and carries no uid/gid. Set `global.security: generic`
> to restore hardening; set `runAsUser`/`runAsGroup` explicitly under
> `securityContext.pod` if you relied on the old rails uid/gid.

## Deploy-tool dialect

Key: `global.deployTool`.

A third chart-wide axis, independent of [Profiles](#profiles) and
[Security posture](#security-posture): which tool consumes the rendered
manifests. Selects the dialect of ordering and lifecycle metadata the chart
emits — plain Helm (`generic`), werf (`werf`), or ArgoCD (`argocd`).

Allowed values: `generic`, `werf`, `argocd`. Invalid values fail loudly at
render time (also schema-rejected before any template runs, since `global.*`
is propagated into this library chart too).

### Resolution order

```
global.deployTool  ->  global.werf.annotations (deprecated)  ->  werf service values present  ->  "generic"
```

1. `global.deployTool` — explicit, validated against the enum.
2. `global.werf.annotations` (deprecated boolean) — an explicit `true`/`false`
   override of the werf branch, kept for one minor in favour of
   `global.deployTool`.
3. werf service values present (`global.werf.version`, `global.werf.name`, or
   a hand-written `werf.name`) → `werf`.
4. otherwise → `generic`.

**werf is auto-detected** — it injects `global.werf.version` and
`global.werf.name` on every deploy, so a werf consumer needs no
`deployTool` configuration at all.

**ArgoCD cannot be auto-detected.** Helm exposes no `env` function
(`helm template` → `function "env" not defined`, verified on Helm v4.2.3),
and nothing in `.Release` or `.Capabilities` distinguishes ArgoCD's
repo-server from a plain `helm template` run. (`.Capabilities.APIVersions.Has
"argoproj.io/v1alpha1"` was considered and rejected: it false-positives for
any plain-Helm consumer whose target cluster happens to run ArgoCD for
something else, silently changing emitted metadata.) ArgoCD consumers must
set `global.deployTool: argocd` explicitly — once, in the Application or
ApplicationSet template, rather than per app:

```yaml
spec:
  source:
    helm:
      valuesObject:
        global:
          deployTool: argocd
```

### Behaviour matrix

| Concern | `werf` | `argocd` | `generic` |
|---|---|---|---|
| ConfigMap / native Secret / ExternalSecret ordering | `werf.io/weight: "-1"` | `argocd.argoproj.io/sync-wave: "-1"` | nothing |
| Workload lifecycle metadata | `werf.io/no-activity-timeout`, `werf.io/failures-allowed-per-replica` | nothing (`Application.spec.syncPolicy.retry` owns this) | nothing |
| `replicasOnCreationAnnotation` fallback | `werf.io/replicas-on-creation` | empty (`""`) — `spec.replicas` stays omitted; seed it via `Application.spec.ignoreDifferences` instead | empty (`""`) |
| ExternalSecret `force-sync` | `force-sync: <now>` (per-render, default on) | omitted entirely by default — a per-render timestamp is permanent drift; `global.externalSecrets.forceSync: true` opts back in to a stable per-revision value instead | `force-sync: <now>` |
| `global.checksumAnnotations` default | `false` | `true` — there is no `helm upgrade` event, so this hash is the only config-driven rollout trigger | `false` |
| ExternalSecret `refreshInterval` default (2.11.0) | `10000h` | `1h` — without `force-sync` it is the only thing that picks up a rotated secret | `10000h` |
| `helm.sh/hook` on ConfigMap/ExternalSecret | Helm hook phases (`global.hooks.*`) | never emitted — the `global.hooks.*` intent is translated to a `argocd.argoproj.io/sync-wave` instead | Helm hook phases |
| `lookup`/random helpers (`secrets.define`, `secrets.retrieve`, `secrets.retrieve.external`, `config.define`, `common.generateName`) | work | `fail` at render, unless `global.argocd.allowClusterlessLookups: true` | work |
| `app.kubernetes.io/managed-by` | `Helm` | `argocd` | `Helm` |

Why `helm.sh/hook` must never reach ArgoCD: ArgoCD maps `pre-install,pre-upgrade`
to a PreSync hook, which removes the object from the Application's tracked
desired state (no OutOfSync reporting, no selfHeal, no prune if the values
key is later dropped) and applies the default `BeforeHookCreation` policy —
deleting and recreating the object on every sync. For an `ExternalSecret`
with `creationPolicy: Owner` that delete cascades to the generated target
Secret.

### The dialect governs only chart-emitted metadata

`global.deployTool` only changes what the chart itself decides to emit. A
component's own hand-written `annotations:` are passed through verbatim in
**every** dialect — switching the dialect does not scrub them. Verified:
`tests/smoke/values-werf-legacy.yaml` hand-sets
`jobs.run_task.annotations` to `werf.io/failures-allowed-per-replica: "0"`
and `werf.io/fail-mode: FailWholeDeployProcessImmediately`, and both survive
a `--set global.deployTool=argocd` render unchanged. A consumer migrating
off werf must remove such keys from their own values themselves — the
dialect switch is not a filter.

### Escape hatches

- **`global.argocd.allowClusterlessLookups`** (default `false`) restores the
  pre-dialect behaviour of `secrets.define`, `secrets.retrieve`,
  `secrets.retrieve.external`, `config.define` and `common.generateName`
  under `deployTool: argocd`, instead of failing at render. This is a
  **mitigation, not a guarantee**: the guard only fires when the caller
  threads `"root" $` through to the helper, as every in-chart call site and
  each helper's documented `Usage:` line does. A consumer invoking one of
  these helpers the old way — without a `root` key — keeps today's unsafe
  behaviour (blanking or regenerating live cluster data) under ArgoCD
  regardless of this setting, because the guard then has no context to
  resolve the dialect against.
- **`global.compat.instanceInSelector: false`** drops
  `app.kubernetes.io/instance` from generated selectors (`matchLabels`
  only — metadata and pod-template labels are unaffected, except a
  StatefulSet's `volumeClaimTemplates[].metadata.labels` when
  `global.compat.stableVolumeClaimTemplateLabels` is `true`, since that mode
  reuses `matchLabels` there too). **New installs
  only**: selectors are immutable, so flipping this on a live workload is
  rejected by the API server; recovery is delete/recreate
  (`kubectl delete sts --cascade=orphan` for StatefulSets). The instance
  label is otherwise the only per-release discriminator in selectors, so
  pair this with `global.selectorLabels` — merged into both `common.labels`
  and every selector — or two releases of the same app in one namespace will
  cross-select each other's pods.

### `jobs`/`cronjobs` dialect knobs

| Path | Type | Default | Notes |
|---|---|---|---|
| `jobs.<name>.hook` | string (`PreSync`\|`Sync`\|`PostSync`\|`Skip`) | unset | Re-creates the Job on each deploy instead of failing on Job spec immutability. Under `argocd` emits `argocd.argoproj.io/hook: <phase>`; under `generic` (2.11.0) emits `helm.sh/hook`: `PreSync` is `pre-install,pre-upgrade`, `PostSync` is `post-install,post-upgrade`, `Sync` and `Skip` emit nothing. Ignored under `werf`. On a first install a `PreSync` Job runs before the ServiceAccount, ConfigMaps and Secrets of the release exist, so it must not need them. `helm.sh/*` annotations written by hand win. |
| `jobs.<name>.hookDeletePolicy` | string | `BeforeHookCreation` | Override for the hook delete policy, in ArgoCD spelling under both dialects. |
| `jobs.<name>.hookWeight` | string\|int | unset | Order among hooks: `helm.sh/hook-weight` under `generic`, `argocd.argoproj.io/sync-wave` under `argocd` (2.11.0). |
| `cronjobs.<name>.jobAnnotations` | map | unset | Annotations applied to `spec.jobTemplate.metadata` — the spawned Job, not the CronJob itself. |

### What the chart cannot do

These decisions live in the ArgoCD `Application` manifest, not in values —
the chart can emit resource-level hints but cannot make them:

- `spec.ignoreDifferences` for `/spec/replicas` on HPA/KEDA-scaled
  Deployments — only needed if you want `scaling.min` seeded at creation;
  the chart already omits `spec.replicas` when `scaling`/`hpa` is set.
- `spec.syncPolicy.retry` — the only ArgoCD equivalent of the patience
  intent behind werf's `no-activity-timeout` / `failures-allowed-per-replica`.
- `spec.syncPolicy.automated` (`prune`, `selfHeal`) — decides the severity of
  every drift finding the chart's metadata surfaces. The chart can mitigate
  (e.g. `global.persistence.retain`), never decide.
- The cluster's tracking method (`application.instanceLabelKey`, label vs
  `argocd.argoproj.io/tracking-id`) — an `argocd-cm` cluster setting,
  unknowable from a render.
- Release/app name alignment (`spec.source.helm.releaseName`, Application
  name) — must match the release name already baked into existing immutable
  selectors, or see `global.compat.instanceInSelector` above.
- App-of-apps CRD ordering (installing ESO / KEDA / Prometheus-Operator /
  Gateway-API CRDs before this chart's CRD-backed kinds), and the
  `ServerSideApply=true` / `RespectIgnoreDifferences=true` /
  `CreateNamespace=true` sync options.

> The heading anchor `#deploy-tool-dialect` is referenced from
> `values.schema.json` — do not rename this heading.

## Misc

- `priorityClasses` — define `PriorityClass` objects (cluster-scoped). Map of name → spec. Rendered by `chart.priorityclass`.
- `hooks` — Helm hook weights/annotations for release-time orchestration.
- `compat.legacySelectorLabels` — **deprecated, removed in 3.0**. A no-op for every chart-generated selector; use `global.selectorLabels` instead. See the [Global knobs](#global-knobs) table.
- **Top-level passthrough resource names.** `prometheusRules`, `networkPolicies`, `configs`, `nativeSecrets`, `priorityClasses`, `triggerAuthentications`, and `rbac` use the consumer map **key verbatim** as `metadata.name` — the chart does NOT prefix the release/app name. Consumers own and namespace these names to avoid collisions when two charts share a namespace. `prometheusRules`, `networkPolicies`, `priorityClasses` and `triggerAuthentications` carry no `app.kubernetes.io/component` label; `configs`, `nativeSecrets` and `rbac` carry the one of the `cmp` passed to the include.

### Global knobs

Chart-wide values consumed across multiple templates. Each path is read via `dig "global" ...` so the keys are always optional and missing values resolve to the documented default.

| Path | Type | Default | Notes |
|---|---|---|---|
| `global.profile` | string | `generic` | Chart-wide profile default. See [Profile resolution](#profile-resolution). |
| `global.security` | string | `minimal` | Chart-wide securityContext posture (`minimal` \| `generic`), independent of `profile`. See [Security posture](#security-posture). |
| `global.name` | string | unset | Falls back to `app.name` / top-level `name` / `werf.name` / chart name. Used as the application identifier. |
| `global.environment` | string | unset | Falls back to top-level `environment` / `env` / `werf.env` / `default`. Used as the deploy environment identifier. |
| `global.image` | map\|string | unset | Default image used when a component does not set its own: a map (`repository`, `tag`, `pullPolicy`) or a pre-formatted `repo:tag` string. |
| `global.imageRegistry` | string | unset | Registry for map-form images that name none. See [Container](#container). |
| `global.imagePullPolicy` | string | unset | Cluster-wide default pull policy fallback (after component-level, before `Always`/`IfNotPresent` heuristic). |
| `global.imagePullSecrets` | list | unset | Secret names, or `{name: ...}` maps. Fallback `imagePullSecrets` for every pod. A component that sets its own `imagePullSecrets` replaces this list; the two are not merged. |
| `global.hooks.enabled` | bool | unset | Enables Helm hook annotations on chart-managed `ConfigMap` and `ExternalSecret` resources. |
| `global.hooks.weight` | string | `"-5"` | Hook weight emitted alongside `helm.sh/hook` annotations. |
| `global.hooks.preInstallEnvironments` | list | `[]` | Environments where ConfigMap / ExternalSecret resources are rendered as `pre-install,pre-upgrade` hooks. |
| `global.ingress.className` | string | unset | Default Ingress `spec.ingressClassName`. Per-component `<cmp>.ingress.className` overrides. |
| `global.ingress.annotations` | map | `{}` | Chart-wide Ingress annotations merged into every rendered Ingress. |
| `global.probe.<field>` | map | unset | Chart-wide probe field overrides. Slots between profile default and per-component value. See [Probes](#probes). |
| `global.envFrom.configs` / `.secrets` | list | unset | Chart-wide `envFrom` projections. See [`envFrom` shape and rails-profile phantom defaults](#envfrom-shape-and-rails-profile-phantom-defaults). |
| `global.securityContext.pod` | map | posture default | Chart-wide pod-level `securityContext` defaults merged over the `global.security` posture. |
| `global.securityContext.container` | map | posture default | Chart-wide container-level `securityContext` defaults merged over the `global.security` posture. |
| `global.prometheusEndpoint` | string | unset | Default `serverAddress` for KEDA `ScaledObject` Prometheus triggers. Required when any trigger has `type: prometheus` and no explicit `serverAddress`. |
| `global.monitoring.releaseLabel` | string | unset | When set, injects `release: <value>` onto every ServiceMonitor / PodMonitor / PrometheusRule so kube-prometheus-stack's default `release` selector discovers them (e.g. `kube-prometheus-stack`). |
| `global.pdb.minAvailable` | int\|string | unset | Fallback `minAvailable` for PodDisruptionBudgets, used when no per-component PDB bound is set. Wins over `global.pdb.maxUnavailable`. |
| `global.pdb.maxUnavailable` | int\|string | `25%` | Fallback `maxUnavailable` for PodDisruptionBudgets. PDB bound precedence: `<cmp>.pdb.minAvailable` > `<cmp>.pdb.maxUnavailable` > `global.pdb.minAvailable` > `global.pdb.maxUnavailable` > `25%`. |
| `global.secretStore` | string | unset | Chart-wide default `secretStoreRef.name` for ExternalSecrets. Per-secret `secrets.<name>.secretStore` overrides it. Required (here or per-secret) whenever `secrets` are defined, else the render fails. |
| `global.externalSecrets.apiVersion` | string | `external-secrets.io/v1` | ExternalSecret apiVersion. Set `external-secrets.io/v1beta1` for clusters running ESO < 0.14.0 (which do not serve `v1`). Validated against those two values. |
| `global.externalSecrets.forceSync` | bool | dialect-dependent: `true` under `generic`/`werf`, `false` under `argocd` | Stamps `force-sync: <now>` on every rendered `ExternalSecret` so ESO re-reconciles on each `helm upgrade` — but this rewrites the annotation every render (GitOps diff noise), which under `deployTool: argocd` is permanent drift, so the default flips to omitted there. Set `false` under `generic`/`werf` for a stable per-revision value (`force-sync: <Release.Revision>`) instead of the timestamp; set `true` under `argocd` to opt back into a stamped annotation — still the stable per-revision value there, never a timestamp. See [Deploy-tool dialect](#deploy-tool-dialect). |
| `global.externalSecrets.refreshInterval` | string | `1h` under `argocd`, else `10000h` | Default `refreshInterval`; `secrets.<name>.refreshInterval` wins (2.11.0). |
| `global.deployment.replicasOnCreationAnnotation` | string | unset (`""`) | Annotation key for the "replicas at first install" hint. Falls back to `werf.io/replicas-on-creation` under `deployTool: werf`; stays empty under `argocd` (seed `scaling.min` via `Application.spec.ignoreDifferences` instead) and `generic`. Set to a non-empty string to opt in outside of werf. |
| `global.deployment.minReadySeconds` | int | unset (`10`) | Fallback `minReadySeconds` for every Deployment. Precedence: `<cmp>.minReadySeconds` > `global.deployment.minReadySeconds` > `10`. An explicit `0` at either level is honoured. Deployment only; StatefulSet and DaemonSet ignore it. |
| `global.deployment.progressDeadlineSeconds` | int | unset (omitted) | Fallback `progressDeadlineSeconds` for every Deployment. Precedence: `<cmp>.progressDeadlineSeconds` > `global.deployment.progressDeadlineSeconds` > omitted (Kubernetes default `600`). A `0` at either level is treated as unset. |
| `global.deployment.strategyMaxSurge` | int\|string | unset (`1`) | Fallback `rollingUpdate.maxSurge` for every `RollingUpdate` Deployment. Precedence: `<cmp>.strategyMaxSurge` > `global.deployment.strategyMaxSurge` > `1`. An explicit `0` is honoured at both levels (per component since 2.9.1). |
| `global.deployment.strategyMaxUnavailable` | int\|string | unset (`25%`) | Fallback `rollingUpdate.maxUnavailable` for every `RollingUpdate` Deployment. Precedence: `<cmp>.strategyMaxUnavailable` > `global.deployment.strategyMaxUnavailable` > `25%`. An explicit `0` is honoured at both levels (per component since 2.9.1). Kubernetes rejects `maxUnavailable: 0` together with `maxSurge: 0`. |
| `global.emitEnvironmentLabel` | bool | `true` | Emit `helm.sh/environment: <env>` label on all rendered resources. Set to `false` to opt out of this non-standard label. v3.0 will flip the default to `false`. |
| `global.checksumAnnotations` | bool | dialect-dependent: `false` under `generic`/`werf`, `true` under `argocd` | Chart-wide opt-in to the `checksum/config` pod annotation (see "Roll pods on config change" under [Config & Secrets](#config--secrets)). |
| `global.compat.legacySelectorLabels` | bool | `false` | **Deprecated**, removed in 3.0. Include `version`/`extraLabels` in `common.labels.matchLabels` / `common.affinities.pods.*` — a NO-OP for every chart-generated selector, since no chart.* template supplies those keys. Only affects a consumer template calling those helpers directly with `version`/`extraLabels` in context. Use `global.selectorLabels` instead. |
| `global.compat.instanceInSelector` | bool | `true` | Include `app.kubernetes.io/instance` in every generated selector — and, when `global.compat.stableVolumeClaimTemplateLabels` is `true`, in `volumeClaimTemplates[].metadata.labels` too, since that mode reuses the same selector label set there. **New installs only** — selectors are immutable, so flipping this on a live workload requires delete/recreate (`--cascade=orphan` for StatefulSets). Set `false` under ArgoCD when the Application name may diverge from the Helm release name, and pair with `global.selectorLabels`. See [Deploy-tool dialect](#deploy-tool-dialect). |
| `global.compat.stableVolumeClaimTemplateLabels` | bool | `false` | Use only the stable label subset (`app.kubernetes.io/name`/`component`/`instance` plus `global.selectorLabels`) in a StatefulSet's `volumeClaimTemplates[].metadata.labels`, instead of the full `common.labels` set. The full set includes `helm.sh/chart` and `app.kubernetes.io/version`, which change on every chart/appVersion bump — and Kubernetes forbids updating `volumeClaimTemplates` on an existing StatefulSet, so that bump's `helm upgrade` fails with `spec: Forbidden`. **NEW INSTALLS ONLY**: turning this on for an existing StatefulSet hits that identical `spec: Forbidden` error, because it mutates the same immutable field. The only migration is `kubectl delete sts <name> --cascade=orphan` followed by `helm upgrade` — verified non-disruptive (pod UID unchanged, both PVC UIDs retained) but a **one-way door per StatefulSet**: `volumeClaimTemplates` labels only apply at PVC creation, so pre-existing PVCs keep their original 7-key label set and ordinals carry mixed label sets after migration. v3.0 will flip the default to `true`. |
| `global.compat.chartLabelInPods` | bool | `true` | Emit `helm.sh/chart` on pod templates. Its value changes with every chart version and so restarts all pods on a chart bump. Setting `false` restarts them one last time. v3.0 will flip the default to `false` (2.11.0). |
| `global.compat.namespacedClusterRoles` | bool | `false` | Append the release namespace to per-component ClusterRole and ClusterRoleBinding names. Changing it creates new objects and removes the old. v3.0 will flip the default to `true` (2.11.0). See [RBAC](#rbac). |
| `global.selectorLabels` | map | unset | Labels added to both `common.labels` and every generated selector. Use as a stable discriminator when `global.compat.instanceInSelector` is `false`. A key that collides with a chart-emitted label (e.g. `app.kubernetes.io/component`) **overrides** it rather than being emitted twice. Immutable in practice — changing these on a live workload also requires delete/recreate. Also lands in `volumeClaimTemplates[].metadata.labels` when `global.compat.stableVolumeClaimTemplateLabels` is `true`. Per-component overrides: [`<cmp>.selectorLabels`](#per-component-selector-labels). |
| `global.extraLabels` | map | unset | Labels merged into `common.labels` on every resource. NOT added to selectors — see `global.selectorLabels` for that. Overriding a label that `<cmp>.networkPolicy` selects (`app.kubernetes.io/name`, `component`, `instance`) fails the render, because the policy would not match the pods (2.11.8). On a StatefulSet these labels also land in `volumeClaimTemplates[].metadata.labels`, which is immutable in practice — changing this on a live StatefulSet requires delete/recreate — **unless** `global.compat.stableVolumeClaimTemplateLabels` is `true`, in which case `extraLabels` is excluded from `volumeClaimTemplates` (only `global.selectorLabels` still reaches it there). |
| `global.annotations` | map | unset | Annotations merged into workloads (Deployment/StatefulSet/DaemonSet/Job/CronJob), ConfigMap, Secret, ExternalSecret, Service, ServiceAccount, PDB, PVC, PodMonitor, NetworkPolicy, RBAC, PriorityClass, ScaledObject and TriggerAuthentication. A resource's own `annotations` wins on key conflict. **Not** applied to HPA, VPA, HTTPRoute, PrometheusRule or ServiceMonitor (set those per-resource), nor to Ingress (use `global.ingress.annotations`). |
| `global.deployTool` | string | `werf` when werf service values are present, else `generic` | Selects the dialect of ordering/lifecycle metadata the chart emits (`generic`\|`werf`\|`argocd`). ArgoCD cannot be auto-detected and must be set explicitly. See [Deploy-tool dialect](#deploy-tool-dialect). |
| `global.ordering.configWeight` | string\|int | `-1` | Ordering weight for ConfigMaps and native Secrets. Emitted as `werf.io/weight` under `werf` and `argocd.argoproj.io/sync-wave` under `argocd`. Falls back to the legacy top-level `werf.configWeight`. |
| `global.ordering.secretWeight` | string\|int | `-1` | Ordering weight for ExternalSecrets. Same emission rule as `configWeight`. Falls back to the legacy top-level `werf.secretWeight`. |
| `global.persistence.retain` | bool | `false` | Protect standalone PVCs from deletion: emits `helm.sh/resource-policy: keep`, plus `argocd.argoproj.io/sync-options: Prune=false` under `deployTool: argocd` (where `resource-policy` alone is inert, since ArgoCD never runs `helm install`/`upgrade`). **PVC-scoped only**: under `deployTool: argocd`, `PriorityClass` and `ClusterRole`/`ClusterRoleBinding` also carry `Prune=false`, but unconditionally — independent of this flag, since those are cluster-scoped objects that can be shared across Applications. It is **not opt-out-able** there: a conflicting `sync-options` value in a resource's own `annotations` is merged into the union, not substituted, so the chart's `Prune=false` always survives — deliberately asymmetric with `helm.sh/resource-policy: keep`, which a resource's own annotations *can* override. |
| `global.argocd.allowClusterlessLookups` | bool | `false` | Allow `secrets.define`, `secrets.retrieve`, `secrets.retrieve.external`, `config.define` and `common.generateName` to render under `deployTool: argocd` instead of failing. Mitigation only — see [Escape hatches](#escape-hatches). |
| `global.werf.annotations` | bool | unset | **Deprecated**, removed in 3.0 — explicit override for emitting werf-style annotations. Superseded by `global.deployTool`. |

## Public helpers

Utility templates a consumer chart may `include` directly. Stable public API (`common.*`, `config.*`, `secrets.*`).

| Helper | Signature (dict keys) | Notes / caveats |
|---|---|---|
| `common.indent` | `value`, `spaces` (default 2) | Indents every line after the first by `spaces`; first line is not indented. |
| `common.dbUrl` | `type` (default `postgres`), `host`, `port`, `name`, `user`, `password`, `options` | `user`/`password` are interpolated **verbatim, not URL-encoded** — pre-encode any value containing `@ : / ? #` (e.g. wrap with `urlquery`). Fails if `host`/`name` missing. |
| `common.formatUrl` | `protocol` (default `https`), `host`, `path` | Defaults to **https**; pass `protocol: "http"` to opt into insecure transport. Emits a leading newline — pipe through `trim`. Fails if `host` missing. |
| `common.generateName` | `prefix`, `separator` (default `-`), `length` (default 8) | **Non-deterministic** (uses `randAlphaNum`) — re-renders on every `helm upgrade`; do not use for stable resource names. |
| `generateName` | `name`, `suffix` (required) | **Deterministic** `<name>-<suffix>`, stable across renders — pass a deterministic, content-derived suffix (an image tag, digest, or `common.configChecksum` hash). **Do not pass `.Release.Revision` under ArgoCD**: ArgoCD always renders at revision 1, so the suffix never changes and the resource silently stops being replaced on each sync; prefer `jobs.<name>.hook` there instead of name-suffixing. Prefer this helper (not `common.generateName`) for Job/CronJob names that must not churn. |
| `common.format` | `value`, `type` (`yaml`\|`json`\|`raw`, default `yaml`) | Renders `value` in the chosen encoding. |
| `common.renderTemplateOrDefault` | `name`, `context`, `default` | Renders named template; falls back to `default` when the result trims empty. Emits a leading newline — pipe through `trim`. |
| `common.mergeValues` | `src`, `dest` | Wraps Sprig `merge $dest $src`: **dest-wins** — keys already present in `dest` are NOT overwritten by `src` (shallow-biased, not a true deep override merge). |
| `common.env.secretRef` | `name`, `secretName`, `key`, `optional` | Emits a single `valueFrom.secretKeyRef` env entry. |
| `common.env.configMapRef` | `name`, `configMapName`, `key`, `optional` | Emits a single `valueFrom.configMapKeyRef` env entry. |
| `common.env.fieldRef` | `name`, `fieldPath` | Emits a single `valueFrom.fieldRef` env entry. |
| `common.dbPool` | `workers` **or** `cpu` (millicores `500m` or cores `2`), `threads`, `extra` (default 5) | `ceil(workers)×ceil(threads)+extra`, or `workers+extra` without `threads`. Fails when neither `workers` nor `cpu` is given. Worker-per-core pool sizing (Puma/Sidekiq). `extra: 0` is treated as unset (falls back to 5). Fails when the derived worker count is not positive (e.g. an unparseable `cpu`). |
| `config.define` | `root`, `name` (default `config`), `key`, `value`, `ns`, `type` (`full`\|`value`, default `full`) | Existing ConfigMap value via `lookup`, else `value`. `full` emits `KEY: "value"`; `value` emits the bare string for composing inside a tpl'd value. Refuses to run under `deployTool: argocd` (see `common.argocd.requireCluster`). |
| `secrets.retrieve` | `root`, `name` (default `secrets`), `key`, `ns`, `type` (`full`\|`value`) | Existing Secret value via `lookup`, else empty. Offline/Helm-only. |
| `secrets.define` | `root`, `name`, `key`, `value`, `ns`, `type`, `var` (`base`\|`hex`), `generate` (default `true`) | Existing Secret value, else `value`, else a generated 64-char random (`generate: true`) or empty (`generate: false`). |

## Where things live in templates

| Concern | Template | Helper |
|---|---|---|
| Workload composition | `templates/_deployment.tpl`, `_statefulset.tpl`, `_daemonset.tpl`, `_job.tpl`, `_cronjob.tpl` | `templates/common/_workload.tpl` |
| Pod spec | (inside workloads) | `templates/common/_pod.tpl` |
| Container spec | (inside pod) | `templates/common/_container.tpl` |
| Labels/annotations/naming | (everywhere) | `templates/common/_general.tpl`, `_helpers.tpl` |
| Affinity / topology | (inside pod) | `templates/common/_affinities.tpl` |
| Language profile defaults | (inside container) | `templates/common/_profile.tpl` |
| Security posture defaults | (pod + container securityContext) | `templates/common/_profile.tpl` (`common.security`) |

> Include-API casing: prefer lowercase `chart.serviceaccount` / `chart.binaryconfigmap` (canonical, matching `chart.service` / `chart.configmap`). The camelCase `chart.serviceAccount` / `chart.binaryConfigmap` names are deprecated aliases retained for one minor.
