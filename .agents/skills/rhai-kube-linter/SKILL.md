---
name: rhai-kube-linter
description: Onboard a repository with Helm or Kustomize manifests to kube-linter and analyze kube-linter failures. Recommend the best evidence-based combination of kube-linter checks for the repository's actual manifests, classify findings with manifest evidence, propose narrowly scoped exceptions, propose approval-gated onboarding (config, shared lint script, Makefile target, GitHub Actions workflow), and remediate findings to a green day-one build. Use when asked to set up or run kube-linter, choose kube-linter checks, lint Helm charts or Kustomize overlays, fix or interpret kube-linter findings — including RBAC findings for operators and RHAI module operators that deploy other operators. Not for deploying to clusters, Go source linting, or general security audits.
---

# RHAI kube-linter onboarding and failure analysis

Assess a repository's Helm or Kustomize manifests, recommend the
kube-linter check combination that fits them, analyze failures with
evidence, and — only after explicit approval — onboard the repository
with a config and one shared lint entry point, then remediate findings
to green. This skill never implements a linter, renderer, or RBAC
analyzer; it runs kube-linter and reasons about its output.

## Hard limits

- **Assessment and proposals only until approved.** Never write consumer files
  without explicit approval of the exact proposed file set/diff; expanded scope
  needs renewed approval. Sole exception, disclosed and never authored:
  the Kustomize chart-pull renderer cache (Kustomize recipe).
- **Manifest fixes only inside the remediation loop**
  ([remediation recipe](recipes/remediation.md)): easy fixes in
  verified batches, decisions asked, and `ignore-check` annotations
  a last resort on explicit choice. No fix is proposed before the
  manifest's source of truth is established — markers, generator, or
  hand-maintained. Never edit a manifest or
  its generator source outside that loop — not even to silence a
  finding.
- **Never weaken checks to get green.** Every omission, exclusion, or
  exception needs manifest evidence and rationale; necessary operator
  permissions are evidence to explain, not grounds for blanket RBAC
  exemptions.
- **No cluster access, deployment, or runtime testing.** A finding is not
  proof of live behavior; a pass is not proof of runtime correctness.
- **No history investigation, chart regeneration, or application-source
  debugging** to explain a finding — evidence is the linted/rendered
  resources plus checked-in chart, overlay, and configuration.
- **No Secret values or credentials** in reports or examples.

If asked to do any of these, decline and record it as a proposed next step.

## Workflow

1. **Discover scope.** Lint targets (chart roots, Kustomize
   roots/overlays), rendering profiles, repository role, the manifest
   pipeline, and existing lint entry points and configs.
   Read only checked-in files; never run mutating targets to discover
   scope. For RHAI modules and operands,
   the deploying operator's checked-in config is the authority for
   actual manifest locations (see
   [recipes/module-operator.md](recipes/module-operator.md)).
2. **Load recipes** per the routing table — only what the content justifies.
3. **Render and inspect** each profile per its format recipe.
4. **Propose checks and assess failures.** Build the check-selection
   matrix from the inspected renders and observed diagnostics — never
   from source YAML alone; classify findings from the final lint.
5. **Summarize the assessment** using the [assessment checklist](#assessment-checklist).
6. **Approval gate.** Present the proposed file set/diff; write nothing to the
   consumer repository until approved (excepting the chart-cache write).
7. **Onboard** the approved config, engine, profile registry, and
   workflow using actual repository facts.
8. **Remediate findings** to zero or advisory mode
   ([remediation recipe](recipes/remediation.md)).
9. **Rerun** the canonical entry point CI uses; confirm the outcome.

Steps 6–9 loop: dispositions and adaptations re-enter the approval
gate.

## Recipe routing (lazy loading)

Load the applicable format recipe(s) first, then the single most-specific
repository recipe; load the entry-point recipe before proposing onboarding
files.

**Mixed repositories:** when targets include a controller and plain
application workloads, load the operator (or module-operator) recipe
for the controller **and** the application recipe for the applications
— operator-recipe noise exclusions must never suppress checks
application workloads require.

| Load | When the repository/target actually contains |
|---|---|
| [recipes/helm.md](recipes/helm.md) | A Helm chart (`Chart.yaml`) as a lint target |
| [recipes/kustomize.md](recipes/kustomize.md) | Kustomize roots, overlays, or bases as lint targets |
| [recipes/application.md](recipes/application.md) | Plain application workloads — also the non-controller targets of a mixed repository |
| [recipes/operator.md](recipes/operator.md) | A controller managing its own CRDs that does not install other operators |
| [recipes/module-operator.md](recipes/module-operator.md) | A module operator deploying other operators/operands (detected from manifest content, not repository names) |
| [recipes/entry-point.md](recipes/entry-point.md) | Always, before proposing onboarding files (step 6) — the lint engine, profile registry, workflow, and PR description |
| [recipes/remediation.md](recipes/remediation.md) | Driving findings to zero (step 8) — the fix loop |

**Uncertainty rule:** if unresolved role or profile facts would change which
recipes apply, the lint targets, or the proposed configuration, ask the
consumer — do not guess by loading a broader recipe set. Missing
*external* evidence (e.g. operand RBAC in another repository) is
reported as unknown, never guessed.

## Canonical command contract

- Run kube-linter via pinned `go run`:
  `GOFLAGS= GOWORK=off GOTOOLCHAIN=auto go run golang.stackrox.io/kube-linter/cmd/kube-linter@v0.8.3 lint …`.
  Pin by **module version**, never an unpinned module or moving ref — the
  recorded command is the evidence of what ran. `GOFLAGS=`/`GOWORK=off`/
  `GOTOOLCHAIN=auto` keep the invocation standalone. A missing Go toolchain
  or unreachable module proxy is a missing prerequisite, not a pass.
- **Record the module pin in every report.** A source-built binary
  self-reports version `development` — the pin is the evidence, not the
  version output.
- Assessment renders/reports stay in fresh private scratch outside the
  consumer tree; the onboarded engine streams renders instead
  ([entry-point recipe](recipes/entry-point.md)). Only
  `schema-validation` downloads schemas.
- **Run invocations from bash files, never zsh one-liners.** zsh applies
  history modifiers inside double quotes (its `:r` once rewrote `$var:ro`
  to `…varo`), masquerading as tool bugs.
- Render Helm charts and Kustomize roots externally; never lint them
  directly. Pins, provenance, and caller-owned Helm: format recipes;
  onboarding: the entry-point recipe.

## Check-selection policy

- Start from the attributed baseline in
  [templates/kube-linter.yaml](templates/kube-linter.yaml): the OpenDataHub
  operator configuration (revision recorded in the file), with
  `doNotAutoAddDefaults: true`, `addAllBuiltIn: false`, a categorized
  include-list, and the custom CEL checks.
- **The baseline is a candidate set to adapt, not a policy to copy.** Every
  enable, omission, preservation of an existing consumer check, or
  customization needs manifest evidence and rationale in the check-selection
  matrix. The baseline's comments are that project's policy intentions — not
  proof of immutable tags, complete secret protection, or CIS/RHAI compliance.
- **Record every adaptation inline in the proposed config.** A disabled,
  omitted, or customized check carries its rationale in the config itself:
  the manifest evidence, the trade-off (what signal is lost), and what
  still guards the concern. Include-list entries stay in place so the
  re-arm path is one deleted line. A config that silently drops checks is
  not a valid adaptation.
- Extra built-in checks are candidates when the manifests justify them; never
  an all-built-ins dump.
- Preserve existing consumer kube-linter configuration, custom checks, and
  annotations; explain proposed differences rather than replacing them.
- Exceptions: the narrowest workable scope — object-level annotations
  only as a last resort ([remediation recipe](recipes/remediation.md));
  a global exclusion needs explicit scope and rationale. Never exempt
  all operator RBAC or remove required permissions just to pass.

## Failure semantics

`KUBE_LINTER_FAIL_ON_FINDINGS` defaults to `true`; `false` downgrades only
selected-check findings. Invalid values and operational/mixed results fail.

## Evidence discipline

- **Prove every check and renderer claim with a reproducer.** A
  fires/silent or coverage claim is established only by a minimal
  fixture — a positive control that must fire and negative controls
  that must stay silent — run through the pinned linter; never by
  source reading or documentation alone. Static traces have mispredicted
  firing (`no-rolling-update-strategy`, `dnsconfig-options`) and a
  fixture corrected an overclaim in this skill's own comments
  (`dangling-servicemonitor`); renderer-behavior claims get the same
  treatment.
- `tests/custom-checks.sh` runs the fixture controls in `tests/fixtures/`
  for the custom CEL checks — the template by default, or any config
  adapted from it as an argument. Verify adaptations this way:
  hand-copied CEL expressions are where typos slip in (one adaptation
  compared a RoleBinding's namespace with itself, silencing the
  control). A silent positive control is a control failure, not
  evidence: it must exit non-zero with the expected check name and
  count, and `no valid objects found` voids it — an unquoted YAML 1.1
  boolean-like scalar (`y`, `n`, `yes`, `no`, `on`, `off`) in a fixture
  label decodes as a boolean and silently drops the object.
- `tests/integration.sh` (failure semantics, make/CI integration) and
  `tests/engine.sh` (SARIF fingerprint distinctness and stability) cover
  the shared engine.
- Evaluate structured results together with exit status and stderr; use
  object metadata for attribution.
- A NetworkPolicy selects pods by pod-template labels — a Deployment's
  own metadata labels are insufficient evidence (controller/operand
  distinction guidance: the module-operator recipe).
- Do not infer live policy behavior solely from static diagnostics,
  empty-versus-explicit namespace serialization, or generated-looking
  paths (report the observation without investigating provenance).
- Missing or external operand RBAC, runtime-generated objects, aggregation,
  inherited permissions, admission behavior, and platform defaults are
  coverage gaps unless statically established — never claim kube-linter
  validates effective runtime RBAC containment.
- Per profile: never concatenate alternative overlays or charts into a fake
  deployment context to silence cross-resource checks.

## Assessment checklist

Summarize in the conversation and write a file only when requested.

- **Scope.** Role, profiles, rendering inputs and provenance, exact pinned
  commands, and operator-config citations (repository, file, revision) for
  operator-deployed targets.
- **Check selection.** Decisions and manifest evidence.
- **Findings.** Profile, check, resource, evidence, and classification
  (observed issue, expected requirement, rendering/tool limit, or unresolved).
- **Verdict.** One line up front: blocking findings (fix before merge),
  expected findings (no action), informational (review recommended), and
  pending exceptions (the team applies them). The verdict requires
  successful render AND lint stages — a failed render means zero findings
  were evaluated, so the verdict is "assessment incomplete," never "ready
  to onboard." Expected findings still fail the lint command until the
  proposed exceptions are applied; the pending-exceptions count reflects
  that.
- **Outcome.** Findings policy, stage exit statuses, and coverage gaps.
- **Proposals.** Narrow exceptions with rationale, onboarding diff, and canonical command.

## Maintenance

When changing a pin, verify affected checks, flags, and rendering, then
record the reason.
