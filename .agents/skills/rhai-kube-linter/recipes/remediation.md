# Remediation recipe

**Load this recipe when** driving assessed findings to zero — workflow
step 8, or a later engagement on an already-onboarded repository. The
loop consumes the assessment's classified findings; it never discovers
scope or reselects checks. Load the repository recipes first:
their analysis (the module-operator containment guidance, for example)
is the evidence behind every option presented here. The goal is a green
build on the first lint-enabled pull request — green by resolving or
reporting findings, never by hiding them.

## Before the loop starts

Show the user a summary of the findings first — the loop never starts
on an unseen list. One line per classified finding the loop will
consume: profile, check, object, the assessment's classification, and
the handling the loop proposes for it (easy fix, decision, or advisory
candidate). Findings the assessment left unresolved are listed as
decisions, not silently dropped. The blanket easy-batch approval below
is asked only after this summary has been shown, and covers exactly
the findings on it — a finding that first appears later (a re-lint
surfacing a new one) is shown to the user before it can enter any
batch.

## The loop

One round = one batch of fixes, then one re-lint. Every fix is applied
to the checked-in source the render draws from — chart template, base,
overlay, or the generator source behind them — never to rendered
output. Before any fix is proposed, establish the manifest's source of
truth from the repository's build definition: for a generated manifest
the code — kubebuilder markers, the packaging script — is the source,
not the manifest. A fix is never proposed against a manifest whose
provenance is unestablished — unknown provenance is a decision
finding, never an easy-batch edit — and every fix proposal names the
stage it edits. Repeat until the findings list is empty or the user
stops.

1. **Easy fixes: batch, apply, report.** A fix is easy when it is
   local to one source document, does not remove or weaken a check, and
   has an unambiguous safe value named by the linter itself
   (`seccompProfile: RuntimeDefault`, `runAsNonRoot: true`,
   `allowPrivilegeEscalation: false`, an explicit rolling-update
   strategy). RBAC verbs, bindings, and permissions are never easy:
   narrowing them changes what the operator can do at runtime. Ask once
   for blanket approval when the loop starts — only after the findings
   summary above has been shown; after that, apply each
   easy batch directly and report the diff applied.
2. **Decision findings: ask.** Ask when a finding's fix has a
   security or RBAC trade-off, needs a value the assessment cannot
   derive (resource limits, capabilities), or is a custom-check
   proposal. Present the finding, its manifest evidence, and the
   options — fix (with the proposed diff), custom check (below),
   annotation (last resort, below), or leave for advisory mode — then
   apply the user's choice.
3. **Verify each batch with one re-lint** of the profile's canonical
   entry point. A fix counts only if its finding is gone and no new
   finding appeared; otherwise revert it and move it to the decision
   list. An unverified fix is not applied.
4. **Stop** when no findings remain or the user says stop.

## Generator-backed manifests

Controller repositories rarely hand-write their corpus: Go source
carries kubebuilder markers (`//+kubebuilder:rbac`, CRD-schema,
webhook), controller-gen expands them into the `config/` kustomize
files, and a packaging step — often kustomize output piped through
helmify or a repository script — turns those into the chart that
renders. Marker detection is the trigger to think carefully about
where a change must land: kubebuilder or code-generator annotations
in Go source, a generator's version annotation in a manifest, or a
manifests make target each signal generated artifacts and start this
analysis. Before fixing anything, establish that pipeline from the
repository's own build definition (Makefile targets, packaging
scripts, CI): which artifact is generated from which, which stages
the repository regenerates, and whether each generated output is
checked in and deployed. The method is generic across generators:
enumerate every target and script that writes to the linted corpus —
each defines one generated component; everything else is
hand-maintained — and use the generator's own interface, not text
search, to see what those inputs produce. Its CLI documents the
directives it accepts (markers, annotations, tags); re-running the
repository's own invocation into private scratch yields the
authoritative parsed output of those directives, diffable against
the deployed copies: identical to its regeneration means generated
and in sync — fix at the generator input; content the regeneration
lacks means hand-maintained with the directives a parallel copy —
fix the deployed source. Grep only locates directive occurrences; it
cannot validate or aggregate them. A generator input whose output is
neither —
markers expanding into a transient config/rbac while a
hand-maintained chart carries the deployed role — is a parallel
definition, not the source of truth: fix the deployed source, and
surface marker realignment as a team follow-up. The fix targets the
earliest
stage the finding's field flows through — marker, scaffolded
manifest, kustomize base, or chart template — never a downstream
generated copy: a hand-edit there is reverted by the next
regeneration. Regenerate with the repository's own pinned toolchain
and commit the regenerated artifacts as part of the fix — running
the mutating target here applies the fix; it is neither the scope
discovery nor the finding-explanation the hard limits restrict. The
batch re-lint then verifies the finding is gone. Marker fixes follow
the same classification as any other: RBAC verbs are never easy, and
a CRD-schema change is an API change — both decision findings. A fix
that needs application logic rather than manifests is a decision
finding proposed to the team; the loop does not edit application
code.

## Custom-check proposals

A finding whose right resolution is a new or adapted CEL check — a
documented platform-provided identity that `sa-subject-exists` cannot
know, for example — is proposed to the user, never applied silently:
which identities or patterns to trust is a policy decision. A proposal
may ride in an easy batch only when it is mechanical — verifiable
entirely with the existing fixture controls (`tests/custom-checks.sh`
with the adapted config); everything else waits for the user.

## Annotations are the last resort

An `ignore-check.kube-linter.io/<check>` annotation silences a check
for one object — it removes signal, it does not resolve a finding.
Offer it only after the fix, custom-check, and config-adaptation paths
are all exhausted, and only on an explicit user choice — never inside
an easy batch, never bundled into a broader approval: every manifest
edit and annotation is its own explicit decision. When offering it,
state in full:

- **what signal is lost** — the check's concern, concretely, for that
  object;
- **the suppression scope** — that object only; never escalate an
  object annotation to a config-level exclusion while the annotation
  suffices;
- **the re-arm path** — delete the annotation line, plus the tracking
  issue.

If the user has not seen the lost-signal statement, the annotation has
not been offered.

## Green day one

The deliverable is one pull request: the approved onboarding file set —
engine, profile registry, workflow, config — plus the loop's manifest
fixes and any advisory overrides. When the loop ends with findings
still present — confirmed-necessary permissions, unresolved
classifications, declined fixes — offer advisory mode for the affected
profiles: the per-profile `export KUBE_LINTER_FAIL_ON_FINDINGS = false`
override with its rationale and re-arm comment ([entry-point
recipe](entry-point.md)). The pull request is green while the findings
stay visible in Code Scanning; surface every remaining finding and the
downgrade in the PR description. Never silence or omit a check to
reach green instead: advisory mode reports a finding, an annotation
would hide it.
