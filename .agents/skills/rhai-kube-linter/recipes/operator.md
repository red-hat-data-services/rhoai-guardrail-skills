# Ordinary operator repository recipe

**Load this recipe when** the repository ships a controller/operator that
manages its own custom resources (kubebuilder-style `config/` layout, CRDs, a
controller manager Deployment) and does **not** install other operators or
operands. If the manifests declare deploying other operators or operands,
switch to the module-operator recipe. Compose with the Helm and/or Kustomize
format recipe.

## What an operator legitimately needs

Assess these areas from the checked-in manifests; each maps to baseline or
candidate checks:

- **Controller identity:** dedicated service account (not `default`), explicit
  `serviceAccountName` in the manager pod template.
- **RBAC scope:** role bindings matched to what the controller watches and
  manages — namespace-scoped roles for namespaced operands, ClusterRoles only
  for cluster-scoped or watch-across-namespaces needs. Record API groups,
  resources, verbs, and `resourceNames` scoping.
- **Workload hygiene on the manager pod:** liveness/readiness probes
  (kubebuilder scaffolds `/healthz` and `/readyz` — a missing probe is usually
  a real gap), resource requests/limits, non-root security context,
  `readOnlyRootFilesystem`, no privilege escalation.
- **Read-only root filesystem:** when `no-read-only-root-fs` fires, check
  whether the controller writes to `/tmp` for certificate rotation or
  leader-election files. Prefer a narrowly scoped `emptyDir` mount at the
  required path while keeping `readOnlyRootFilesystem` enabled; classify an
  exception as expected only when the write is demonstrated and cannot be
  redirected. Do not disable the check globally.
- **Availability:** leader election is normal for controllers; a single
  replica with leader election enabled is a deliberate design, not
  automatically a `minimum-three-replicas` defect.
- **Network:** a NetworkPolicy for the controller's own pods, selected by the
  manager pod-template labels (not the Deployment's metadata labels); metrics
  access considered in the policy.
- **Webhooks (if present):** cert-manager or manual certificates, Service
  ports, and the `ValidatingWebhookConfiguration`/`MutatingWebhookConfiguration`
  objects.

## Where controller manifest fields live

Kubebuilder repositories generate part of the corpus from Go source:
`//+kubebuilder:rbac` markers expand into the manager role, CRD-schema
markers into the CRDs, webhook markers into the webhook configurations;
`config/manager/manager.yaml` and the kustomize bases and overlays are
scaffolded manifests the generator does not rewrite. Many controllers
then package the built kustomize output into a Helm chart — kustomize
build piped through helmify, or a repository script — which makes the
chart templates generated artifacts too, while a hand-maintained chart
is itself the source. The source of truth is determined per manifest,
never per repository: the same repository can hold marker-generated,
scaffolded, and hand-maintained artifacts side by side, and the split
can disconnect — markers whose generated config/rbac is neither
checked in nor deployed leave the chart as the deployed truth and the
markers a parallel definition that drifts (fix the chart; marker
realignment is a team follow-up). No manifest amendment is proposed
before the repository's actual pipeline (Makefile targets, packaging
scripts, CI) establishes where that specific manifest's fields live
and which stage is deployed. The fix targets the earliest stage the
field flows through —
marker, scaffolded manifest, kustomize base, or chart template — and a
hand-edit of a downstream generated copy is reverted by the next
regeneration ([remediation recipe](remediation.md)). Fixes needing
application logic rather than manifests are decision findings
proposed to the team. Detecting the markers — `//+kubebuilder:...`
in Go source, the controller-gen version annotation in a CRD, a
`make manifests` target — is itself the trigger for this analysis:
never propose a change to a manifest that markers may generate
without tracing where the change must land first. Trace it through
the generator's own interface — the generic method in the
[remediation recipe](remediation.md): controller-gen documents its
markers (`<generator> -w`, `-ww` for arguments; generators with
required options need them, e.g. `rbac:roleName=x -w`), and its
scratch regeneration diffed against the deployed copies separates
the outcomes — an artifact identical to its regeneration is
generated and in sync (fix the markers); an artifact with content
the regeneration lacks is hand-maintained and the markers a parallel
copy (fix the artifact; realign the markers as a team follow-up).

## Interpreting RBAC findings — necessary access vs unrelated breadth

- `access-to-secrets`, `access-to-create-pods`: the controller may genuinely
  watch or create these. Classify as expected requirement **only** when the
  checked-in RBAC and the controller's documented/watched resources support
  it; an unrelated broad grant stays an observed issue.
- **Secret access splits by rule shape, not by access alone.** The baseline's
  `rbac-secrets-mixed-resources` check fires when secrets share a rule with
  other resources — the shape behind a real incident class: the
  data-connect-hub manager role granted the full kubebuilder verb set
  (including update) on configmaps, secrets, serviceaccounts, and services in
  one rule, so secrets inherited the broadest verbs of unrelated resources.
  A dedicated secrets rule with only the verbs the controller uses is the
  expected-requirement shape; a mixed rule is an observed issue even when
  secret access itself is legitimate. Both data-connect-hub and the feast
  module operator's deployed operand fixed it exactly this way: secrets split
  into their own rule, update dropped.
- **The redundant update verb.** `rbac-redundant-update-verb` fires when a
  rule grants both update and patch. Controllers reconcile with patch;
  update (full object replacement) on top of it is an over-grant unless the
  controller demonstrably replaces whole objects. kubebuilder scaffolds
  generate the full verb set on owned resources, so expect this finding on
  generated roles: classify against the controller's actual reconcile
  behavior, and fix the kubebuilder markers (`// +kubebuilder:rbac:`) rather
  than the generated artifact.
- `wildcard-in-rules`: wildcards scoped to the operator's own CRD API group
  are common and usually acceptable (record the group); wildcards across core
  or unrelated API groups need justification.
- `cluster-admin-role-binding`: essentially never justified for an ordinary
  operator; treat as an observed issue unless the repository demonstrates a
  specific requirement.
- **Cluster-wide scope needs a cluster-scoped reason.**
  `rbac-clusterrole-namespaced-only` fires when a ClusterRole's rules
  reference only resources known to be namespaced — at that point a
  namespace-scoped Role is strictly tighter. The check is an allowlist of
  built-in namespaced resources, silent on anything it cannot classify:
  custom resources (their scope lives in the CRD, unreadable by a
  per-object check), subresource forms like pods/exec, and wildcards. A
  firing therefore means every rule references built-in namespaced
  resources; classify it against the controller's watch scope, and check
  whether the ClusterRole is bound only through RoleBindings — that shape
  is already effectively namespace-scoped. A custom resource the operator
  watches never triggers this check; assess its scope from the CRD
  directly.
- **Unscoped write on RBAC objects is a standing escalation risk.**
  `rbac-write-rbac-escalation` fires on unscoped create/update/patch/delete
  on roles, clusterroles, rolebindings, or clusterrolebindings in the RBAC
  API group. The escalation semantics are conditional, not automatic: the
  API server rejects a role write that adds permissions the writer does
  not hold and a binding to a role the writer does not fully hold, unless
  the writer also carries `escalate` or `bind`. Write-on-RBAC alone
  reshapes access only within the holder's own permissions — but it is the
  standing precondition that composes into full self-escalation the moment
  `escalate` or `bind` appears, which is why the broad write is flagged
  regardless. Rules scoped with `resourceNames` never fire the check: a
  non-empty `resourceNames` list makes a rule grant scoped access (get,
  update, patch, delete on the named objects; list/watch with a matching
  metadata.name field selector) or nothing at all (create carries no name
  at authorization time, so a `resourceNames` rule never authorizes it —
  a dead grant and a misconfiguration, not an escalation). Module
  operators installing operand RBAC (pattern (a) in the module-operator
  recipe) and RBAC-scoping controllers are the legitimate shapes; scope
  update/patch/delete with `resourceNames` wherever the operand set is
  enumerable, and give create its own separately justified unscoped rule —
  never prescribe `resourceNames` for create, it breaks installation.
- A single replica or legitimate secret access does **not** justify a global
  exclusion of `minimum-three-replicas` or `access-to-secrets`. If HA is
  genuinely not required, propose a narrow object-level annotation as a
  last resort ([remediation recipe](remediation.md)) or handle the
  finding via advisory mode.
- **Subject completeness is covered only by the baseline's custom check.**
  v0.8.3 has no builtin check for a ServiceAccount subject missing its
  `namespace`, and the OpenAPI schema does not require it (the rule lives
  in API-server validation code, which rejects a ClusterRoleBinding with
  such a subject on apply; a RoleBinding subject without a namespace is
  valid — it defaults to the binding's own namespace). The baseline's
  `sa-subject-namespace` CEL custom check (templates/kube-linter.yaml) is
  scoped to ClusterRoleBindings accordingly and catches it statically; if
  the consumer's config lacks an equivalent, propose it. A namespace-less
  subject may be a deliberate fragment completed by the consuming
  Kustomize overlay (see the Kustomize recipe) — classify against the
  composition context.
- **Subject existence is covered only by the baseline's custom check.**
  v0.8.3 has no builtin check for a binding subject naming a
  ServiceAccount that no manifest creates (`non-existent-service-account`
  covers only pod specs), and such a binding renders and schema-validates
  cleanly while granting nothing once applied. The baseline's
  `sa-subject-exists` CEL custom check (templates/kube-linter.yaml)
  catches it on rendered output; it stays silent when the corpus contains
  no ServiceAccounts at all, so platform-managed fragments remain
  lintable. Kustomize `namePrefix` cannot produce this defect — the
  NameReference transformer rewrites subjects to the referenced object's
  final name in every build topology — only a hardcoded subject that
  matches nothing does (a split build, a post-hoc replacement, or a
  hand-written reference).
- **A grant on the manager role is not necessarily manager-used.**
  Operators commonly provision RBAC for the workloads they deploy (for
  example, a Role for a cronjob ServiceAccount that execs into an init
  pod). When the manager's own demonstrable behavior does not cover a
  grant, classify the manager-held copy as unproven excess and note that
  workload-facilitation may explain it — that lives in controller logic
  and needs the consumer to confirm.

## Extra check candidates (with evidence)

Every firing/noise classification recorded here was confirmed with a
reproducer — a minimal fixture with a positive control that must fire
and negative controls that must stay silent, run with the pinned
kube-linter. Static source traces are hypotheses, not evidence; in
validation they mispredicted two of the checks below.

- `no-rolling-update-strategy` — confirmed to fire on a Deployment with
  no explicit `spec.strategy` (absent type does not match the required
  regex). Absence defaults to RollingUpdate, so this encodes a
  make-it-explicit policy preference, not a defect.
- `no-node-affinity` — confirmed to fire when affinity is unset. For a
  single-replica leader-elected controller this is deliberate deferral
  (feast's scaffold carries a commented-out affinity TODO); treat as
  informational. `no-anti-affinity` — confirmed to fire from 2 replicas
  without inter-pod anti-affinity, silent at 1 replica or unset.
- `dangling-service`, `mismatching-selector` — silent on confirmed
  renders where Services and selectors are wired correctly; candidates
  only when a profile actually renders the related deployment set.
- Confirmed noise on idiomatic operator controller manifests — do not
  propose for controller targets: `dnsconfig-options` (fires on every pod
  without dnsConfig), `restart-policy` (fires on every Deployment
  omitting the redundant `restartPolicy: Always`),
  `minimum-three-replicas` (fires on the deliberate single replica of a
  leader-elected controller). These exclusions are scoped to controller
  resources only — application workloads in the same repository are
  assessed per the application recipe, which may require these checks
  (`dnsconfig-options` when `dnsConfig` is set, `minimum-three-replicas`
  for HA-class services).

## Commonly expected findings for this role

Checks that frequently fire as "expected requirement" on operator
manifests. Classification starting points only — every finding still
needs manifest-specific evidence, but these give the team context for
why a check fires on their operator when it wouldn't on a plain
application. The RBAC rows expand in
[Interpreting RBAC findings](#interpreting-rbac-findings--necessary-access-vs-unrelated-breadth)
above.

| Check | Why it fires on operators | Typical classification |
|---|---|---|
| `access-to-create-pods` | Operators that deploy or manage workloads need pod creation permissions | expected requirement (when scoped to the operator's namespace) |
| `access-to-secrets` | Controllers read config, TLS certs, and credentials from Secrets | expected requirement only in the dedicated-rule shape; secrets sharing a rule with other resources is an observed issue (`rbac-secrets-mixed-resources`) |
| `rbac-redundant-update-verb` | kubebuilder scaffolds generate the full verb set on owned resources | classify against the reconcile loop's actual verbs; fix the kubebuilder markers, not the generated artifact |
| `wildcard-in-rules` | Some operators manage broad resource sets (all resources in their group) | expected requirement (when scoped to the operator's own CRD API group) |
| `non-isolated-pod` | Operator namespaces often lack NetworkPolicies in the chart | observed issue (add a default-deny policy with allow rules for the API server, webhook traffic, and any other required ingress) |
| `no-read-only-root-fs` | Controllers writing to `/tmp` (cert rotation, leader election files) | fix (narrow `emptyDir` mount at the required path, keep `readOnlyRootFilesystem` enabled) |
| `latest-tag` | Scaffolded manifests from kubebuilder sometimes use `:latest` in dev overlays | observed issue (pin to a digest or tagged version) |

## Handoff

Map observations to check decisions, narrow exception proposals, and concise
evidence using the [assessment checklist](../SKILL.md#assessment-checklist).
Use the shared entry-point contract for onboarding, base RBAC findings on
manifests and documentation, and resolve findings with the
[remediation recipe](remediation.md).
