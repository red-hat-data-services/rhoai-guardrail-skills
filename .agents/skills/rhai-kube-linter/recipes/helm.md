# Helm chart assessment recipe

**Load this recipe when** a lint target is a Helm chart: a directory containing
`Chart.yaml` (or a packaged chart `.tgz`). Do not load it for Kustomize roots
or plain manifest directories.

## Step 1 — Establish chart facts from checked-in artifacts

Read, without executing anything:

- `Chart.yaml` — name, version, `apiVersion`, declared `dependencies`.
- `values.yaml` — defaults. Note keys that gate conditional resources
  (`{{- if .Values.x }}`) and any `namespace`-style keys the chart itself
  takes — a chart-level namespace value and the release namespace are
  **distinct inputs** (verified: a chart whose NetworkPolicies read
  `.Values.namespace` while workloads fall back to `.Release.Namespace`
  renders the policies namespace-less under defaults but namespaced when the
  value is set).
- `templates/` — workload kinds, pod-template labels, service accounts,
  probes, resources, security contexts, conditional blocks, hooks.
- `crds/` — chart CRDs; `helm install` always applies them, so the lint
  render includes them via `--include-crds` (Helm 4 defaults it to false).
- Documented deployment profiles — README, values files, Makefile/deploy
  scripts, CI invocations. These are the source of the rendering profile:
  release name, namespace, values files, `--set-string`-style overrides in
  their documented order.

**Remote inputs.** The pinned renderer fetches remote inputs (values URLs,
remote chart dependencies, `http(s)://` references) exactly as the
documented invocation specifies. Record each remote input and its source in
the report's provenance — the pin plus the recorded inputs are the record
of what ran. The pin plus URL does not identify mutable content: a remote
input on a moving ref (branch) can change between assessment and CI;
record its resolved revision or content digest, along with a digest of
each rendered profile, so later runs are comparable.

Record each fact with its source path — this becomes the source/profile
mapping in the report.

## Step 2 — Resolve the rendering profile

**Values resolution order:**

1. **The consumer's documented install invocation, first.** Makefile deploy
   targets, CI, install docs, operator code that renders the chart.
   Reproduce its values files and typed overrides verbatim — repeated `-f`
   files in order (later files win; earlier files' untouched keys survive)
   and `--set-string` overriding files (all verified under the pinned
   Helm 4). Record where every input came from.
2. **Minimal generated lint values, only when no documented invocation
   exists anywhere.** Scratch-only, minimal (namespace plus whatever the
   chart requires to render), each input's source or explicit assumption
   documented. Never add an override just to remove a finding.
3. **Defaults-only comparison — optional.** The chart's own `values.yaml`
   alone is a legitimate extra diagnostic run (it shows what the chart
   ships), never a required second profile. If normal rendering requires
   values that are unavailable, do not fabricate a defaults pass.

**Documented invocations with placeholders.** A documented install can
carry `--set x=<placeholder>` gating a conditional template. Substitute
a documented explicit assumption and record it. Sanity-check the
direction: a correct substitution only adds findings — more of the
corpus renders — never removes one; removal signals a wrong
substitution.

**Render-relevant translation of install commands.** Translate only
rendering inputs: release name, `--namespace`, values files, typed
overrides, `--api-versions`/`--kube-version` capabilities, and — only when
the documented profile selects them — `--is-upgrade`, hook handling. The
lint render always passes `--include-crds` (chart CRDs are part of what
`helm install` deploys; omitting them would be a silent coverage gap).
Never forward deployment flags (`--wait`, timeouts, cluster
credentials); record what was omitted. Install/upgrade/conditional branches
not selected by the documented profile are coverage limits, not covered
behavior.

**Transcribe value overrides one per line.** A comma-separated
`--set 'a=1,b=2'` in the documented invocation is never copied as one
string. Transcribe it as repeated single-quoted `--set`/`--set-string`
flags, one per line — Helm appends both forms to the same ordered override
list (later occurrence wins), so the render is identical. Prefer an
annotated Bash array when the value set needs explanation: per-line
trailing comments are legal inside array assignments but not inside
continued commands. Each value stays single-quoted; a value containing
commas, spaces, or glob characters gets its own flag (no `\,` escaping).
Verify the transcription once by comparing the rendered profile digest
against the comma-form output, and record the normalized form. Prefer
`--set-string` whenever Helm would coerce the value's type.

**Dynamic install-time inputs** (image refs resolved at deploy, cluster
state, platform environment) are not available statically. Record them as
coverage limits; a run using a checked-in fallback value is partial
coverage, not exact as-installed evidence.

## Step 3 — Render externally with pinned Helm 4

Every chart renders through the pinned Helm 4 CLI into one scratch
multi-document file, which kube-linter then lints:

```
GOFLAGS= GOWORK=off GOTOOLCHAIN=auto go run helm.sh/helm/v4/cmd/helm@v4.3.2 template \
  <release> <chart-root> --namespace <ns> [-f values...] [--set-string k=v...] \
  > <scratch>/profile.yaml
```

- Pipe every kube-linter invocation on a render — findings, the
  inventory pass, historical verification — through the same pinned yq
  filter as the engine (`GOFLAGS= GOWORK=off GOTOOLCHAIN=auto go run
  github.com/mikefarah/yq/v4@v4.54.3 eval --header-preprocess=false
  'select(. != null)' -` — the flag keeps a leading comment-only
  document a real null document the filter can drop), so assessment
  and CI lint the same stream: comment-only and empty documents drop,
  a kindless content document still fails closed, and a render that
  filters to nothing is an operational error. The scratch file keeps
  the raw render — the filter applies at lint time; the evidence
  artifact is never rewritten.
- Helm 4 is required even when the consumer uses Helm 3 — document
  compatibility differences, never silently downgrade. The Helm 4 module
  needs Go >= 1.26. See the entry-point recipe for consumer prerequisites.
  The pinned invocation is the evidence of what rendered.
- External rendering runs in **normal mode**: `required`/`fail` template
  errors abort the render (verified: nonzero exit, error naming the
  template and value, zero bytes of output). A failed render blocks the
  profile — never lint partial or empty output, and never fall back to
  kube-linter's native chart rendering.
- Verify flags against the pinned binary (`template --help`), not
  default-branch docs.
- Build the invocation with safe Bash argument arrays — repeated `-f` and
  `--set-string` flags and values with spaces survive verbatim; never
  `eval` or whitespace-split a command string.
- Dependencies declared in `Chart.yaml` must already be vendored under
  `charts/`; the render does not fetch them. Missing dependencies are
  blocked coverage — never run `helm dependency update`.
- Chart plugins and post-renderers are not executed; report them as limits.

## Step 4 — Verify what was actually assessed

Findings are **positive evidence only**: the JSON report's `Reports[]`
entries (and their `.Object.Metadata.FilePath`) appear exclusively for
objects a check produced a diagnostic on. A cleanly assessed object has no
entry — absence from the findings never proves a resource was not assessed.

To positively enumerate what the render loaded, run a separate analysis-only
inventory pass on the same pinned linter against the rendered file with an
always-firing custom CEL check:

```yaml
customChecks:
  - name: inventory
    description: "analysis-only: enumerate assessed objects"
    remediation: "n/a"
    template: "cel-expression"
    params:
      check: |
        "assessed"
```

Completeness caveat: kube-linter skips objects carrying
`kube-linter.io/ignore-all` or `ignore-check.kube-linter.io/<check>`
annotations before any check evaluates, so an ignore-annotated object is
absent from inventory findings too. With an external render this is now
directly searchable — account for such annotations in the rendered file
before treating inventory absence as evidence; otherwise the coverage
conclusion stays **unknown**.

## Generated manifests

`crds/` files are typically generator-emitted — the generator often
records itself in the file (controller-gen leaves a
`controller-gen.kubebuilder.io/version` annotation) — and can start
with `---`. Helm 4 then renders `--include-crds` output whose first
document is comment-only, and kube-linter v0.8.3 would report it as
`failed-to-load-object` on a non-defect; the pinned yq filter —
assessment and engine alike (Step 3) — drops null documents before
linting, and `--header-preprocess=false` is what makes the leading
case drop-able. A document with content but no kind still reaches the
linter and fails closed.

A generated file's shape is the generator's, not a hand-edit target:
fixes go to the generator input — the marker or source — per the
[remediation recipe](remediation.md).
When fix viability depends on whether regeneration preserves a shape,
re-run the repository's own pinned generator invocation — its Makefile
is the authority — with output redirected to private scratch instead
of the repository path, never the mutating target, and compare against
the checked-in file. This establishes provenance; it is not the
regeneration-to-explain-a-finding the hard limits forbid.

## Interpretation pitfalls

- **Namespace inputs are distinct.** The release namespace (`--namespace`)
  and a chart-level namespace value are different knobs. Serialize nothing
  by assumption: a namespace absent from the rendered YAML does **not**
  prove a live defect — Helm/Kubernetes apply release-namespace defaulting
  at install time, which static assessment does not simulate. Never rewrite
  rendered namespaces or weaken a check to make the artifact disappear;
  classify with the render as evidence.
- **NetworkPolicy:** a policy selects pods by **pod-template labels** in its
  effective namespace — a Deployment's own metadata labels are insufficient
  evidence. Do not infer live policy behavior from `""` versus explicit
  namespace serialization.
- **Externally provided objects:** service accounts, CRDs, policies, or
  operator-created workloads that live outside the chart are not in the
  render. `non-existent-service-account` on an out-of-chart account is a
  rendering-context observation, not proof the account is missing at install
  time — classify accordingly and state the assumption.
- **Conditional resources:** findings cover the selected rendering profile.
  Say so explicitly in the report; do not present them as findings for every
  installation profile.
- **Hooks:** hook manifests that render are assessed like any other object;
  note their install/upgrade-only semantics when classifying findings.

## Extra check candidates (only with manifest evidence)

- `dangling-service`, `dangling-networkpolicy`,
  `dangling-networkpolicypeer-podselector`, `mismatching-selector` — when the
  render includes the full related set (workloads + Services + policies) in
  one context.
- `liveness-port` / `readiness-port` — when probes and container ports are
  both declared.
- `minimum-three-replicas`, `no-anti-affinity`, `no-node-affinity`,
  `no-rolling-update-strategy` — for HA-class services where the chart's
  replicas/topology justifies them.
- Do not force cross-resource checks on partial bundles (e.g. a chart that
  only renders policies while workloads live elsewhere).

## Handoff

Use the [assessment checklist](../SKILL.md#assessment-checklist) and retain
the mapping between chart, profile, and values. The shared entry point uses
pinned Helm 4 with `--include-crds` and lints the rendered stream; resolve
findings with the [remediation recipe](remediation.md).
