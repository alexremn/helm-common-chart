SHELL := $(shell command -v zsh 2>/dev/null || command -v bash 2>/dev/null || command -v sh 2>/dev/null || printf '%s\n' /bin/sh)

HELM ?= helm
SMOKE_DIR ?= tests/smoke
GOLDEN_DIR ?= tests/golden

.PHONY: lint lint-library lint-smoke lint-negative render-smoke golden-update golden-check assert-smoke lint-consumer \
        validate validate-kubeconform validate-kube-linter determinism-check

# Phase C1 — validation tooling.
KUBECONFORM_VERSION ?= v0.7.0
KUBE_LINTER_VERSION ?= v0.8.3
KUBECONFORM_CACHE ?= /tmp/kubeconform-cache
K8S_VERSIONS ?= 1.24.0 1.28.0 1.31.0 1.33.0 1.36.0

lint: lint-library lint-smoke lint-negative

lint-library:
	$(HELM) lint .

SMOKE_VARIANTS := generic werf-legacy image-resolution features profile-generic profile-rails profile-python profile-go \
                  httproute-serviceport \
                  mixed-profiles \
                  daemonset hpa vpa networkpolicy networkpolicy-egress secret rbac servicemonitor \
                  monitor-release \
                  prometheusrule toplevel-passthrough priorityclass triggerauth automount \
                  automount-pod-default securitycontext security-decoupled sa-not-created \
                  job-podannotations cronjob-history-zero zero-values pdb-podmonitor-pvc-sa-annotations \
                  config-secret-annotations \
                  tpl-scoping ingress-no-tls ingress-no-host extsecret-namespaced \
                  no-environment-label \
                  hpa-statefulset \
                  scale-to-zero \
                  ingress-map-nopaths \
                  hex-secret \
                  nodeaffinity-legacy \
                  envfrom-empty \
                  probe-nonmap \
                  priorityclassname-numeric \
                  daemonset-minready-zero \
                  podmonitor-endpoints \
                  service-appprotocol \
                  persistence-nameless \
                  labels \
                  long-name \
                  security-minimal tpl-envraw \
                  schema-global \
                  hyphen-component \
                  intorpercent safename labelctx label-override affinity-legacy affinity-legacy-no-env affinity-map podannotations daemonset-flat \
                  lowercase-aliases \
                  sidecars \
                  schema-reserved-keys \
                  global-pdb-minavailable \
                  global-pdb-maxunavailable-zero \
                  global-deployment-rollout \
                  extsecret-datafrom \
                  extsecret-properties-map \
                  config-checksum \
                  httproute httproute-redirect httproute-multi httproute-timeouts httproute-both \
                  agentgatewaypolicy \
                  annotations \
                  werf-service-values \
                  argocd \
                  argocd-hooks \
                  hooks-generic \
                  selector-labels selector-labels-component \
                  vct-stable-labels \
                  string-coercion configs-from-files image-global-string \
                  keda-trigger-options extsecret-generated \
                  affinity-selector-labels affinity-helpers networkpolicy-ports \
                  podmonitor-options monitor-release-override statefulset-options \
                  env-list image-empty-tag cronjob-long-name \
                  helpers \
                  pull-secrets-strings securitycontext-fields extra-services-options job-identity \
                  config-dict-layers config-env-unlisted keda-paused-zero configs-indented-file \
                  label-numeric extsecret-empty-data config-dict-verbatim job-identity-scalar-holder \
                  extsecret-generated-only \
                  sidecar-privileges rbac-pod-identity extsecret-refresh-argocd extsecret-refresh-global \
                  networkpolicy-egress-inferred networkpolicy-types-allow-all networkpolicy-pod-labels networkpolicy-same-name-shared networkpolicy-subchart-name capabilities-drop-empty servicemonitor-service keda-fallback keda-trigger-metadata \
                  probes-phases probes-shared-fields enabled-false ingress-tls-empty-map \
                  volumes-native compat-3-0 image-merge job-hooks-helm \
                  service-traffic-distribution topology-spread-selector scaledjob all \
                  all-configs null-keys null-keys-entrypoints capabilities-null privilege-escalation-null privilege-escalation-inherited security-null networkpolicy-map-form security-null-fields all-config-dict all-same-name all-persistence-mixed sidecar-capabilities sidecar-drop-list disabled-entrypoints httproute-default-port httproute-rule-fields

# Lint the smoke chart and render every value set. Used by CI.
lint-smoke:
	( cd $(SMOKE_DIR) && \
	trap 'rm -f Chart.lock charts/common-*.tgz; rmdir charts 2>/dev/null || true' EXIT && \
	$(HELM) dependency build --skip-refresh >/tmp/common-smoke-deps.log && \
	for variant in $(SMOKE_VARIANTS); do \
	  $(HELM) lint . -f values-$$variant.yaml || exit $$?; \
	  $(HELM) template smoke . -f values-$$variant.yaml >/tmp/common-smoke-$$variant.out || exit $$?; \
	done )

# Render outputs without linting (faster for iterating).
# Normalizes `force-sync: <timestamp>` to a fixed string so golden diffs are stable.
render-smoke:
	( cd $(SMOKE_DIR) && \
	trap 'rm -f Chart.lock charts/common-*.tgz; rmdir charts 2>/dev/null || true' EXIT && \
	$(HELM) dependency build --skip-refresh >/tmp/common-smoke-deps.log && \
	for variant in $(SMOKE_VARIANTS); do \
	  $(HELM) template smoke . -f values-$$variant.yaml \
	    | sed -E 's/force-sync: ".*"/force-sync: "<NOW>"/' \
	    | sed -E 's/^( *TOKEN: ).*/\1<HEX>/' \
	    >/tmp/common-smoke-$$variant.out || exit $$?; \
	done )

# How a render is stored in, and compared against, a golden. Helm's blank-line
# emission changes between PATCH releases, and whoever regenerates a golden
# rarely runs the helm version CI pins, so a raw text golden turns every helm
# bump into a red check whose diff is entirely empty lines — exactly what
# blocked the v2.6.1 release (70 variants, zero content changes). Blank lines
# and trailing whitespace carry no YAML meaning. Only the golden is normalised:
# kubeconform, kube-linter and determinism-check all read the real render.
GOLDEN_FORM := grep -v '^[[:space:]]*$$' | sed 's/[[:space:]]*$$//'

# Refresh the golden references after an intentional change.
golden-update: render-smoke
	mkdir -p $(GOLDEN_DIR)
	@for variant in $(SMOKE_VARIANTS); do \
	  cat /tmp/common-smoke-$$variant.out | $(GOLDEN_FORM) > $(GOLDEN_DIR)/baseline-$$variant.out; \
	done
	@echo "Golden files updated. Review the diff with 'git diff $(GOLDEN_DIR)' before committing."

# Compare current renders against golden references. Fails on any drift.
# Used by CI to gate accidental template behavior changes.
golden-check: render-smoke
	@rc=0; \
	for variant in $(SMOKE_VARIANTS); do \
	  cat /tmp/common-smoke-$$variant.out | $(GOLDEN_FORM) > /tmp/common-smoke-$$variant.golden; \
	  if ! diff -u $(GOLDEN_DIR)/baseline-$$variant.out /tmp/common-smoke-$$variant.golden; then \
	    echo "FAIL: $$variant render does not match golden. Run 'make golden-update' if intentional." >&2; \
	    rc=1; \
	  fi; \
	done; \
	exit $$rc

# Check the `# want:` / `# not:` lines of every fixture against its render.
assert-smoke: render-smoke
	@rc=0; \
	for variant in $(SMOKE_VARIANTS); do \
	  tests/assert.sh $(SMOKE_DIR)/values-$$variant.yaml /tmp/common-smoke-$$variant.out || rc=1; \
	done; \
	exit $$rc

# Negative render checks — these fixtures MUST fail (invalid input rejected).
# Not part of SMOKE_VARIANTS (would break render-smoke / golden-check).
NEGATIVE_VARIANTS := security-invalid affinity-scalar hpa-badkind extrapodconfig-containers hpa-no-maxreplicas deploytool-invalid argocd-lookup config-define-badtype configmap-nil-value dbpool-missing-input dbpool-bad-cpu agentgatewaypolicy-no-target env-nil-value secret-nil-value strategy-both-zero persistence-nameless-size env-list-nameless networkpolicy-port-unresolved volume-unknown-type extsecret-no-properties rbac-no-serviceaccount keda-cron-no-end probe-port-unresolved component-hyphen-key httproute-port-unresolved extracontainerconfig-collision extrapodconfig-collision configs-glob-empty all-unknown-kind global-null cronjobs-null service-false null-item-volume null-item-spread null-item-sidecar null-item-envfrom null-item-capability null-item-networkpolicy null-item-networkpolicy-port null-item-ingress null-item-ingress-domain null-item-ingress-path null-item-httproute null-item-httproute-filter null-item-trigger null-item-networkpolicy-shared null-item-networkpolicy-from null-item-networkpolicy-shared-to null-item-networkpolicy-port-number null-item-envfrom-global null-item-scaledjob-trigger null-networkpolicy-peer null-networkpolicy-selector null-networkpolicy-except null-networkpolicy-shared-selector null-networkpolicy-shared-labels null-networkpolicy-expressions networkpolicy-from-not-list null-networkpolicy-map-form null-networkpolicy-map-rule null-networkpolicy-map-port networkpolicy-rule-no-dash networkpolicy-rule-no-dash-ports networkpolicy-rule-wrong-key networkpolicy-rule-extra-key networkpolicy-port-typo networkpolicy-key-typo networkpolicy-shared-key-typo networkpolicy-shared-rule-no-dash empty-ingress-domain all-identity-conflict all-job-hyphen-key scaledjob-paused-count scaledjob-bad-number image-tag-over-string extraconfig-merge-key config-dict-multidoc networkpolicy-port-extra-key networkpolicy-types-no-egress networkpolicy-shared-types-no-ingress networkpolicy-block-typo networkpolicy-shared-block-typo networkpolicy-block-typo-same-name networkpolicy-peer-typo networkpolicy-ipblock-typo networkpolicy-selector-typo networkpolicy-shared-selector-typo networkpolicy-label-override networkpolicy-types-not-list networkpolicy-egress-false networkpolicy-shared-not-map networkpolicy-same-name networkpolicy-hidden-job networkpolicy-case-same-name null-networkpolicy-protocol networkpolicy-protocol-empty networkpolicy-dash-same-name capabilities-drop-empty-item capabilities-drop-not-list all-hyphen-key-twin all-same-workload-name all-same-job-name capabilities-drop-blank capabilities-drop-not-name all-same-cronjob-name all-same-role-name

lint-negative:
	( cd $(SMOKE_DIR) && \
	trap 'rm -f Chart.lock charts/common-*.tgz; rmdir charts 2>/dev/null || true' EXIT && \
	$(HELM) dependency build --skip-refresh >/tmp/common-smoke-deps.log && \
	for variant in $(NEGATIVE_VARIANTS); do \
	  if $(HELM) template smoke . -f values-$$variant.yaml >/tmp/common-negative-$$variant.err 2>&1; then \
	    echo "FAIL: $$variant rendered successfully but was expected to be rejected." >&2; \
	    exit 1; \
	  elif ! grep -q '^# error: ' values-$$variant.yaml; then \
	    echo "FAIL: $$variant has no '# error:' line naming the expected failure." >&2; \
	    exit 1; \
	  else \
	    ../assert.sh values-$$variant.yaml /tmp/common-negative-$$variant.err || exit 1; \
	    echo "OK: $$variant correctly rejected."; \
	  fi; \
	done )

# Render+lint a minimal synthetic consumer against the local library to catch
# consumer-facing breakage. Vendored under tests/consumer; runs in CI.
CONSUMER_DIR ?= tests/consumer

lint-consumer:
	( cd $(CONSUMER_DIR) && \
	trap 'rm -f Chart.lock charts/common-*.tgz; rmdir charts 2>/dev/null || true' EXIT && \
	$(HELM) dependency build --skip-refresh >/tmp/consumer-deps.log && \
	$(HELM) lint . -f values.yaml && \
	$(HELM) template consumer-compat . -f values.yaml >/tmp/consumer-render.out && \
	$(HELM) lint . -f values-argocd.yaml && \
	$(HELM) template consumer-compat . -f values-argocd.yaml >/tmp/consumer-render-argocd.out )

# Run all validation gates. Assumes /tmp/common-smoke-*.out exists from render-smoke.
validate: render-smoke validate-kubeconform validate-kube-linter

# kubeconform schema validation against multiple k8s versions.
# Files are fed via stdin because kubeconform only auto-detects .yaml/.json extensions.
validate-kubeconform:
	@set -e; mkdir -p $(KUBECONFORM_CACHE); \
	for variant in $(SMOKE_VARIANTS); do \
	  min="$$(sed -n 's/^# k8s: //p' $(SMOKE_DIR)/values-$$variant.yaml)"; \
	  for ver in $(K8S_VERSIONS); do \
	    if [ -n "$$min" ] && [ "$$(printf '%s\n' "$$min" "$$ver" | sort -V | head -n1)" != "$$min" ]; then \
	      echo "SKIP kubeconform: $$variant @ k8s $$ver (needs $$min)"; continue; \
	    fi; \
	    kubeconform -strict -cache $(KUBECONFORM_CACHE) -ignore-missing-schemas -summary -verbose \
	      -schema-location default \
	      -schema-location 'https://raw.githubusercontent.com/datreeio/CRDs-catalog/6e41066928e40c53fca051e347546547ec96bb43/{{ .Group }}/{{ .ResourceKind }}_{{ .ResourceAPIVersion }}.json' \
	      -kubernetes-version $$ver \
	      - < /tmp/common-smoke-$$variant.out \
	      || { echo "FAIL kubeconform: $$variant @ k8s $$ver" >&2; exit 1; }; \
	  done; \
	done

# kube-linter anti-pattern detection.
validate-kube-linter:
	@set -e; \
	for variant in $(SMOKE_VARIANTS); do \
	  kube-linter lint /tmp/common-smoke-$$variant.out --config .kube-linter.yaml \
	    || { echo "FAIL kube-linter: $$variant" >&2; exit 1; }; \
	done

# Render every variant twice under the argocd dialect, WITHOUT the force-sync /
# TOKEN normalization that render-smoke applies, and diff the raw outputs.
# ArgoCD re-renders on every reconcile, so any per-render variance is permanent
# drift. Variants that legitimately require cluster access can be listed in
# DETERMINISM_EXCLUDE, but prefer letting them fall through to the
# does-not-render skip below: that branch states why a variant was skipped,
# whereas an exclude-list entry only says someone listed it, and would
# permanently suppress a real FAIL if the variant ever started rendering.
DETERMINISM_EXCLUDE :=

determinism-check:
	( cd $(SMOKE_DIR) && \
	trap 'rm -f Chart.lock charts/common-*.tgz; rmdir charts 2>/dev/null || true' EXIT && \
	$(HELM) dependency build --skip-refresh >/tmp/common-smoke-deps.log && \
	rc=0; \
	for variant in $(SMOKE_VARIANTS); do \
	  case " $(DETERMINISM_EXCLUDE) " in *" $$variant "*) \
	    echo "SKIP determinism: $$variant (in DETERMINISM_EXCLUDE)"; continue;; esac; \
	  if ! $(HELM) template smoke . -f values-$$variant.yaml --set global.deployTool=argocd >/tmp/det-a-$$variant.out 2>/dev/null; then \
	    echo "SKIP determinism: $$variant (does not render under deployTool=argocd)"; continue; \
	  fi; \
	  $(HELM) template smoke . -f values-$$variant.yaml --set global.deployTool=argocd >/tmp/det-b-$$variant.out 2>/dev/null; \
	  if ! diff -u /tmp/det-a-$$variant.out /tmp/det-b-$$variant.out >/dev/null; then \
	    echo "FAIL determinism: $$variant renders differently on consecutive runs" >&2; \
	    diff -u /tmp/det-a-$$variant.out /tmp/det-b-$$variant.out | head -20 >&2; \
	    rc=1; \
	  fi; \
	done; \
	exit $$rc )
