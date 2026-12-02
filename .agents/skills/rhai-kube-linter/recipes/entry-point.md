# Onboarding entry-point recipe

**Load this recipe when** proposing the lint engine, profile registry,
and GitHub Actions workflow in the onboarding file set.

## File set and placement

| File | Role |
|---|---|
| `lint-manifests.sh` | Generic single-profile lint engine — never edited when profiles change |
| `lint-manifests.mk` | Profile registry — one explicit target per profile, included by the root Makefile |
| `kube-linter.yml` | Workflow — one matrix job per profile |

Place the engine and registry in the repository's convention for helper
scripts (`hack/`, `scripts/`, `make/`, …) and keep their stems paired;
default to `hack/` when the repository has no convention. Name the files
for the function and the CI lane for the tool (`kube-linter.yml`).

## Lint engine

Copy the [engine template](../templates/lint-manifests.sh.tmpl) and
specialize the config path and kube-linter module pin. One invocation
lints exactly one profile:

```bash
bash ./hack/lint-manifests.sh <profile> <entry-file> <renderer-module> [renderer args...]
```

The renderer's manifest output streams through a module-pinned yq
filter (`select(. != null)` with `--header-preprocess=false` — yq's
default slurps a leading comment-only document into the first real
document's header, leaving the filter nothing to drop on exactly that
case) into kube-linter's stdin — rendered manifests never touch disk. The filter drops null documents — the
comment-only or empty renders Helm emits for conditional templates —
which kube-linter v0.8.3 would otherwise report as operational errors;
a render that filters to nothing still fails as producing no objects.
Only tool reports (plain-text findings, SARIF, diagnostics) use
temporary files, deleted on exit; the SARIF report is kept only in
`KUBE_LINTER_SARIF_DIR`, one file per profile (a slash-separated
profile name flattens to dashes in the file name). Renderer and filter
stderr is never printed — Helm and Kustomize diagnostics can quote
chart values; a render failure reports a line count only.

The entry file must be a file committed to the repository — the SARIF
report attributes every finding of the profile to it, because the render
is a stream and Code Scanning can neither display nor fingerprint
locations that reference it. Use the documented Helm release, namespace,
values, and overrides, preserving argument boundaries and order;
value-override transcription (one single-quoted `--set` per line,
annotated Bash array when the set needs explanation) is in the Helm
recipe. The engine uses Bash 3.2 or later, jq, and a Go toolchain: it
pins `GOTOOLCHAIN=auto` on every `go run`, so a pinned module that
needs a newer toolchain switches to it (printing the informational
switch notice) instead of failing — the base Go version does not have
to be compatible with every pin, and setup-go's `GOTOOLCHAIN=local`
export is overridden. Kustomize uses Helm from the caller's PATH when a root inflates
charts; the generated workflow does not provision Helm, so such roots
need a consumer-added pinned Helm step to lint in CI (Kustomize
recipe). See the format recipes for rendering and provenance.

## Failure semantics

`KUBE_LINTER_FAIL_ON_FINDINGS` controls findings in both local and CI
runs.

| Value | Selected-check findings only | Operational error or mixed result |
|---|---|---|
| unset or `true` | fail | fail |
| `false` | warn and succeed | fail |
| empty or any other value | configuration error | configuration error |

A profile must render successfully before its findings count. The engine
pipes the renderer into kube-linter and keeps both exit statuses: a
renderer that dies mid-stream fails the profile even when the linter
reported clean findings for the partial stream. A renderer killed by
SIGPIPE because the linter exited first — for example on a configuration
error — reports the linter's failure instead, which fails closed. A
render that produces no objects is an operational error. The engine
checks the SARIF, exit status, and tool diagnostics before applying the
findings policy.

## Profile registry and Makefile

- If a Makefile exists, reuse its manifest lint target when it meets the
  canonical command contract; propose adapting an incompatible target in
  the onboarding diff. Otherwise copy the [registry
  template](../templates/lint-manifests.mk.tmpl) next to the engine and
  add the [include line](../templates/Makefile.tmpl) to the root
  Makefile (GNU Make; plain `include`, never `-include` — a missing file
  must fail loudly, and a pattern rule must not replace the enumerated
  targets: a mistyped profile name has to fail with "No rule to make
  target", not lint nothing). The include makes the registry a
  parse-time dependency of every context that copies or parses the
  Makefile — image builds especially: check what the consumer's
  Containerfile copies and runs before adding it, so a `COPY Makefile`
  does not break an image build whose context lacks the registry.
- One explicit `lint-manifests/<profile>` target per deployment context,
  each calling the engine with that profile's documented render command.
  Keep `LINT_PROFILES` in sync with the targets: the aggregate
  `lint-manifests` target runs every profile even after failures and
  fails afterwards, and `print-lint-profiles` prints the list for CI
  matrix discovery.
- **Per-profile failure level.** Findings fail by default. To make one
  profile advisory, set `export KUBE_LINTER_FAIL_ON_FINDINGS = false` as
  a target-specific variable next to its target, with the rationale and
  re-arm path (delete the override line; tracking issue) in a comment
  above it. The `export` is required: makefile-defined variables do not
  reach recipe environments, so without it the override applies only
  when the variable already came from the environment (CI) and a plain
  local run silently stays strict. Advisory downgrades findings only —
  operational errors still fail, and the SARIF report is still
  produced. Surface every downgrade in the PR description. The
  remediation loop's green-day-one exit reuses this override
  ([remediation recipe](remediation.md)).

## CI

In the [workflow template](../templates/github-actions.yml.tmpl), fill
in the default branch and the fallback Go version, then validate the filled-in
workflow with actionlint and a template-injection scanner (for example
zizmor) before proposing it. The Go toolchain is resolved from the
repository itself: a Go repository uses the version its own `go.mod`
declares (`go-version-file`), and the specialized
`__PLACEHOLDER_GO_VERSION__` is the fallback for repositories without
one — set it from the selected tool pins even for a Go repository (the
branch is dead there, but the workflow must not ship a placeholder). The workflow does not provision Helm: a
kustomize root declaring `helmCharts` is unsupported in the CI lane as
generated and needs a consumer-added pinned Helm setup step (Kustomize
recipe) — the runner's preinstalled Helm is a moving host tool, not a
pin. Pinning checks (for
example `verify-pinned-actions`) catch unpinned action references, but
not a `matrix.*` property the matrix never defines — actionlint does,
and one onboarding shipped exactly that bug; zizmor is what catches a
matrix value expanded inline into a `run:` script, which actionlint
does not. Run them on the generated workflow, not the template.

The profile matrix is generated from the registry at run time: a
`profiles` job runs `make -s print-lint-profiles`, converts the output
to a JSON matrix, and the lint job consumes it via `fromJSON`. The
workflow therefore cannot drift from the registry — a profile added to
the registry is linted in CI without a workflow edit, and the registry
is the only file that lists profiles. The discovery job is one checkout
plus make (no Go toolchain, seconds) and fails loudly on an empty
registry. Its runner wiring (`fromJSON` over the job output) is the one
part neither actionlint nor the skill's tests execute against a real
runner — watch the first run of the onboarding. The profile name
reaches the lint script only through the `LINT_PROFILE` environment
variable, validated against the registry's naming rule before use:
inline `${{ matrix.profile }}` expansion in a `run:` script is a
script-injection path, and the profile list itself comes from the
PR-controlled registry. This is defense in depth, not a boundary — a
pull request already controls the engine script the job runs. The
matrix runs one job per profile (`make lint-manifests/<profile>`), so
each profile reports its own status and failed jobs re-run
individually. GitHub Actions uploads each
profile's SARIF after its lint step, including when strict findings fail
it — except on pull requests from forks, where the read-only
`GITHUB_TOKEN` cannot write security events and the upload is skipped:
the lint status still reports, and Code Scanning simply has no results
for the fork run. Each profile has its own Code Scanning category, and every result's
location is the profile's entry-point file (one committed path per
profile — an approximation, since a render combines several source
files). Each result also carries a partial fingerprint — written to
`partialFingerprints.primaryLocationLineHash`, the only key Code
Scanning consumes — built from its rule ID, object identity, and
finding message, so neither two objects failing the same check nor two
diagnostics of one check on a single object (two privileged containers
in a Deployment) merge into one alert. The message is the linter's
phrasing: a reworded diagnostic in a future linter version opens a
fresh alert — acceptable while the linter is version-pinned, and
`tests/engine.sh` guards the scheme against both regression classes.

Record the matrix trade-offs for the consumer: required status checks
must list each profile's job name, so adding a profile also touches
branch protection (the job name is pinned to `kube-linter (<profile>)`
so policy changes never rename a required check; the workflow itself no
longer changes when profiles do), and every job pays one cold
`go run` toolchain start.
The single-lane alternative — one job running `make lint-manifests` and
uploading the SARIF directory — avoids both at the cost of aggregate
status. Path-scoped triggers are possible but skip linting entirely on
unrelated changes; offer them only as an explicit consumer choice.

## Pull-request description

When the consumer wants the onboarding delivered as a pull request, propose
the description from the [PR template](../templates/pr-description.md.tmpl).
Fill every placeholder from the assessment: the Scope table's provenance
column repeats the recorded operator-config citations, the Findings table
is the assessment's classified findings with their handling, and the Fixes
section lists manifest changes the remediation loop applied or the team
approved — findings without an applied fix stay in the table under their
follow-up handling. The
description is consumer content proposed like any other onboarding artifact,
never written to the repository by the skill.
