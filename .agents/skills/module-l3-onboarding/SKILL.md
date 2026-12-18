---
name: module-l3-onboarding
description: Use when onboarding an OpenDataHub module operator to Konflux L3 PR gating. Discover and validate Platform Tools inputs, rehearse the module and optional shift-left suite, and prepare—but do not publish—Tekton, ITS, nudge, and GitOps changes without explicit approval.
user-invocable: true
---

# ODH module L3 onboarding

Onboard one module-operator to Konflux L3 PR gating for the first time. The
workflow is deliberately staged: first discover and validate local inputs, then
optionally rehearse on an authorized disposable cluster, and only then prepare
Konflux/GitOps activation.

## Hard limits

- **Local changes by default.** Do not commit, push, open PRs/MRs, edit shared
  GitOps repositories, or activate a required ITS without explicit approval.
  Approval to edit or rehearse does not authorize committing or publishing.
- **Do not change controller code as part of onboarding.** Report mismatches
  with the parent platform contract. Use a test-only compatibility resource
  only with explicit approval; do not weaken the TCK or claim it validates the
  production handshake.
- **Stage 1 is offline unless requested otherwise.** Static discovery, file
  generation, rendering, schema validation, image-source validation, and
  `module lint` do not prove runtime behavior.
- **Do not guess.** Stop and ask when the module GVK, singleton name, controller
  image binding, Component, target branch, platform version, config directory,
  image digest, shift-left command, credentials, or cleanup owner is unresolved.
- **No placeholders in rendered manifests.** Resolve every PipelineRun and ITS
  field and TaskSpec. If an input is missing, report the blocker, ask for user input.
  render.
- **No unsafe cluster work.** Run runtime rehearsal only on a user-authorized
  disposable OpenShift or HCP cluster. If that authorization is unavailable,
  stop and request it before installation or cleanup.
- **Use the standard tooling image.** Every Platform Tools invocation uses
  `quay.io/stobin/odh-platform-tools:0.3.0`. Operator, operand, and shift-left
  images remain explicit, verified inputs. Pin the operator and operands by
  digest. Pin shift-left by default; only follow a floating test-image channel
  if the owner explicitly approves it, and record the digest actually run.
- **Cleanup is part of the test.** A functional pass with incomplete operand,
  PVC, module, CRD, or HCP-claim cleanup is not a passing onboarding rehearsal.

## Operating modes

Ask which mode the user wants when it is not clear:

| Mode | Scope | Stop point |
|---|---|---|
| `discovery` | Repository and parent-handler inspection only | Identity/input report |
| `stage1` | Generate files and run offline validation | Local diffs and validation evidence |
| `stage1-rehearsal` | Stage 1 plus authorized disposable-cluster install/TCK/shift-left | Runtime result and cleanup evidence |
| `stage2` | Rehearsal plus Konflux/ITS/nudge/GitOps preparation | Local activation diffs; publishing still needs approval |

If the user asks for “Stage 1”, use `stage1` and stop before cluster mutation and
Stage 2 wiring.

## Required inputs

Collect these before writing files:

- module-operator repository and revision/branch;
- receiving Konflux Component and target branch;
- user-confirmed configuration directory for generated tooling files;
- module namespace and expected ODH platform version;
- parent ODH handler path and revision, when available;
- module fixture or evidence that the platform creates it;
- root nudge-file path, normally `release-nudge.yaml`;
- shift-left image digest or approved channel, command, environment, fixtures,
  external services, and JUnit output contract, if one exists;
- authorized disposable cluster and pull credentials for `rehearsal`/`full`.

If no existing layout exists, propose `config/module/`, but wait for
confirmation. Keep module configuration separate from the gate that uses it.
The confirmed directory normally contains:

```text
<config-dir>/module.yaml
<config-dir>/instance.yaml              # when the module fixture is needed
<config-dir>/related-images.yaml        # names only
<repo-root>/release-nudge.yaml          # automatically maintained values
```

A module-specific operand fixture may live under `<config-dir>/`, but it is not
the generic module `instance.yaml`.

## Workflow

### Step 0 — Inventory and establish scope

Inspect repository rules, deployment docs, charts/overlays, CRDs, CI, test
images, release inputs, and the parent ODH handler. Use the Platform Tools
reference to cross-check its registration under
`opendatahub-operator/internal/controller/modules`. Check `.tekton/` and
[verify the PR build branch](references/konflux-wiring.md#step-1--verify-components-and-branches)
before writing files. Record this table:

| Field | Evidence |
|---|---|
| Module GVK and singleton name | |
| Controller Deployment/container/init container | |
| Controller image key | |
| Operand related-image keys | |
| Handshake ConfigMap name/read path | |
| Application/module namespace | |
| Operand/instance namespace | |
| Module fixture ownership | |
| Shift-left command and report path | |
| Cleanup owner and order | |

### Historical breakage research

During discovery, mine the module's real Jira history before selecting
shift-left coverage or claiming what L3 would have caught. Use the configured
Jira REST API v3 credentials; do not use ACLI. Resolve the actual Jira project
and component from evidence rather than assuming that either matches the
repository or module name.

Search by repository name, module GVK and singleton name, controller
Deployment name, parent-handler identity, and known QE test names. Classify
each ticket against what the L3 gate actually validates:

| Class | Examples | L3 claim |
|---|---|---|
| Module/runtime catchable | controller cannot start, wrong controller image, missing related-image binding, module never Ready, fixture failure, shift-left functional failure, cleanup or reporting failure | Say which L3 check would catch it |
| Build/packaging only | hermetic build, lockfile, Dockerfile, manifest path errors caught by an earlier gate | Do not claim L3 coverage |
| Infrastructure/flake | quota, capacity, registry throttling, cluster provisioning | Do not claim L3 coverage |
| Unknown or mixed | Ticket lacks enough evidence | Say the evidence is insufficient |

Record ticket key, failing test or symptom, classification, and the exact L3
check for catchable failures. If Jira access is unavailable, stop this research
portion, report it as pending, and continue only with independent validation.
Never convert unavailable research into an assumption that no relevant history
exists.

### Step 1 — Generate the Platform Tools inputs

Discover the primary CRD, controller Deployment/container, init-container name,
parent-handler image keys, and chart/Kustomize resource names before generating
the final definition.

Create `<config-dir>/related-images.yaml` before generation:

1. Start with the canonical `RELATED_IMAGE_*` operand keys from the parent ODH
   handler and confirm them against the rendered controller Deployment.
2. Remove duplicates and decide explicitly how optional/product-specific keys
   are handled.
3. Bind the controller image through a whole image-source token. When the
   reviewed source already has a controller related-image key, declare that key
   and seed a nudge self-reference such as
   `"{{RELATED_IMAGE_CONTROLLER}}"`. When there is no controller
   related-image contract, use a stable controller-only token such as
   `{{OPERATOR_IMAGE}}`; supply its value from the verified Snapshot at deploy
   time and do not add it to the names-only related-image file. Follow the
   [controller image binding](references/shared-pipeline.md#controller-image-binding)
   checks before deployment.
4. Write names only—never values—in this file:

   ```yaml
   relatedImages:
     - name: RELATED_IMAGE_EXAMPLE
     - name: RELATED_IMAGE_OTHER
   ```

5. Parse the file and verify the names are nonempty and unique. If the handler,
   rendered manifests, and release data disagree, stop and ask rather than
   choosing a list that merely makes generation pass.

If a bootstrap render is needed to discover the keys, write it to scratch and
do not treat it as the authored definition.

Use this Platform Tools runner for generation, linting, deployment, and TCK
execution:

```text
quay.io/stobin/odh-platform-tools:0.3.0
```

If the install source renders multiple CRDs, follow
[Sources with multiple CRDs](references/platform-tools.md#sources-with-multiple-crds).
Use the command below for a single CRD.

Generate the final definition from the real Helm/Kustomize source after the
names-only related-image file exists:

```bash
odh-platform-tools module generate <install-source> \
  --init-container <verified-init-container-name> \
  --related-images-file <config-dir>/related-images.yaml \
  --output <config-dir>/module.yaml
```

For charts whose default resource names differ from the parent operator's
contract, also pass the verified chart values needed to match those names.
For example, a chart with an unwanted `odh-` prefix may require an explicit
`--values namePrefix=` override.

Create a names-only related-image file from the template. Keep the root
`release-nudge.yaml` separate and do not overwrite the names-only file with
resolved values. If the nudge file is missing, follow
[Seed the initial nudge file](references/platform-tools.md#seed-the-initial-nudge-file).

Create or validate the module fixture as exactly one cluster-scoped object with
the same GVK and name as `module.yaml`. If the module installs a child operator
but does not create the operand, define a separate operand fixture/setup and
its cleanup policy.

Review the generated definition before continuing:

- the definition name matches the controller's handshake ConfigMap naming/read
  path, or an approved test-only compatibility ConfigMap covers the mismatch;
- the runtime controller image is a whole image-source token: either a real
  controller related-image key or a stable controller-only key such as
  `{{OPERATOR_IMAGE}}`;
- related-image names match the parent handler after intentional optional or
  product-specific exclusions are documented;
- the platform version is an approved input, not an inferred cluster value;
- generated `spec.deploy.imageValues` are understood as fallbacks, not a
  replacement for nudge-driven values.

### Step 2 — Offline validation

Run related-image coverage and definition lint before any cluster work:

```bash
odh-platform-tools module lint \
  --config-dir <config-dir> \
  --nudge-file <repo-root>/release-nudge.yaml \
  --related-images-file <config-dir>/related-images.yaml
```

Use the resolved nudge file for this check when the checked-in file declares
a Snapshot self-reference. Every declared name must resolve to a digest. If only one image file is supplied, the
tooling reports that image checking was skipped; an active L3 gate must supply
both files.

Record:

- exact source revision;
- exact Platform Tools image;
- module definition and fixture paths;
- related-image and nudge paths;
- controller/operand image provenance and pullability;
- lint/render/YAML/schema results;
- unresolved inputs.

Stop here for `stage1`. Report runtime validation as pending rather than
claiming the module works on-cluster.

### Step 3 — Authorized runtime rehearsal

Only continue when the user has authorized a disposable cluster.

Use this sequence when `instance.yaml` is present:

```text
authorize → lint → deploy with instance → existing-instance base TCK
→ wait/verify Ready → shift-left → collect reports
→ clean up operands/data → undeploy
```

Deploy creates the module instance and simulates the platform deployment. Run
the base TCK without its `--instance` flag so it checks the deployed instance
without deleting it; the same instance remains available to shift-left. If no
instance file is supplied, deploy retains controller-only behavior and
`module test --instance` remains available for a temporary TCK-owned fixture.
See the references for the exact path-selection rules.

For a shift-left image, verify before invocation:

- pinned image or owner-approved channel and exact entrypoint/command;
- `KUBECONFIG` and namespace variables;
- credentials and pull secrets;
- whether the image installs anything or expects an existing fixture;
- external services such as S3, OCI registries, or internet TLS;
- report directory and JUnit filename.

### Step 4 — Prepare Konflux activation

Only after Stage 1 and runtime rehearsal pass:

1. Validate Snapshot source repository, revision, branch, Component, and
   candidate operator image digest.
2. Configure [nudge routing](references/konflux-wiring.md#step-2--configure-nudge-routes)
   through the tenant's active `NudgeConfig` or fall back to
   `spec.build-nudges-ref` on operand producer Components. Verify the exact
   Renovate `fileMatch` for the confirmed nudge path.
3. Render a new module PipelineRun under `integration-tests/<module>/` in
   `odh-konflux-central`. Keep separate
   `deploy-module`, `core-tck`, and `shift-left` tasks.
4. Ensure deploy installs the controller package and applies `instance.yaml`
   when supplied, and the core TCK checks that existing instance without owning
   its lifecycle. Follow the
   [instance readiness checks](references/shared-pipeline.md#step-3--run-the-generic-core-tck)
   when rendering the core TCK.
5. When shift-left is configured, render a module-owned `shift-left-task.yaml`.
   Keep the image, command, operand fixture, and JUnit contract in that Task.
   Invoke it after core TCK in the same PipelineRun from a reviewed commit.
6. Gate the rollout capture and must-gather on the pipeline result, not on the
   module deployment alone: run them whenever `$(tasks.status)` is `Failed`, so
   a failing deploy, core TCK, shift-left run, readiness wait, operand setup,
   or any other post-provisioning task still produces a report. Do not include
   `Completed`; that value is a skipped optional task on an otherwise green
   run. Collect and publish before teardown, then clean up in dependency order:
   operands and test data, module instance and Deployment, HCP claim. Follow the
   [reporting gates](references/shared-pipeline.md#reporting-gates) and the
   [teardown order](references/shared-pipeline.md#teardown-order).
7. Validate the PipelineRun with Tekton admission. Pin its path and commit in
   the module ITS and verify the parameter mapping.
8. Keep the ITS optional until a live Konflux PR Snapshot run passes both
   suites, artifact reporting, and cleanup. Report standalone rehearsal and
   live Konflux validation separately.

Do not edit or publish shared GitOps resources without explicit approval.

## Common pitfalls and reference routing

Read only the references justified by the current mode:

- [Platform Tools verification](references/platform-tools.md) — Stage 1 inputs,
  nudge coverage, and rehearsal commands.
- [Module PipelineRun](references/shared-pipeline.md) — task graph, artifacts,
  cleanup ordering, and child-operator/operand examples.
- [Konflux wiring](references/konflux-wiring.md) — Components, nudges, ITS, and
  GitOps submission.

Common pitfalls include:

- child operators that do not create application operands;
- fixture-owning TCK cleanup deleting the module CR before shift-left;
- retained PVCs causing immutable-spec failures on fixed-name reruns;
- finalizers blocking cleanup after the child controller is gone;
- test images assuming a full product installation or external services;
- reporting gated on the module deployment only, so a core TCK or shift-left
  failure leaves no rollout or must-gather evidence;
- mutable or architecture-specific image digests being mistaken for index
  digests;
- parent-handler image keys differing from generated definition keys;
- root nudge files being confused with names-only related-image templates.

The Model Registry material in [references/shared-pipeline.md](references/shared-pipeline.md) is an example of these pitfalls, not a required module architecture.

## Final report

Return a concise report containing:

- selected mode and user-confirmed config directory;
- module identity and evidence sources;
- generated files and exact commands run;
- image/component provenance and selected runner image;
- offline/runtime results and JUnit locations;
- cleanup/reclamation evidence;
- unresolved inputs and the exact next decision required.

Never claim a pipeline or runtime test passed from static YAML validation alone.
