# Konflux wiring

Use this reference only after Platform Tools validation and an authorized
runtime rehearsal have passed. It expands Step 4 of `SKILL.md` and describes
how to prepare local changes; it does not authorize publishing them.

Keep all repository changes local until the user explicitly approves commits,
pushes, merge requests, pull requests, or activation of a required ITS.

## Repositories and ownership

The usual repositories are:

| Repository | Owns | Change type |
|---|---|---|
| Module operator repository | Definition, fixture, related-image contract, nudge values, optional test setup | Module PR |
| `konflux-release-data` | Tenant Components, NudgeConfig, Renovate configuration, ITS registration where applicable | Internal MR |
| `odh-konflux-central` | Module PipelineRun, GitOps mirrors, reusable reporting and provisioning integration | Central PR |

Trace the target tenant's Kustomization and confirm which repository is applied
by GitOps. Use those resources as the source of truth; a central mirror can
lag or use a different layout. If moving a resource into a folder in the active
source, update the Kustomization and verify the rendered object is unchanged.

For a normal pilot, ask the user to fork and clone `odh-konflux-central`, and
to clone `konflux-release-data` directly over the required VPN. The internal
GitLab repository may not support forking. Do not publish from either checkout
without explicit approval.

If internal GitLab or another required repository is unavailable, stop that
part of the workflow and report it as pending. Continue only with independent
local validation.

## Step 1 — Verify Components and branches

Before editing Konflux resources, record:

- receiving module-operator Component;
- operand-producing Components;
- tenant and namespace for every Component;
- module source repository and target branch;
- operand source repositories and branches;
- build image repositories;
- distribution image repositories;
- expected image keys in `release-nudge.yaml`;
- module PipelineRun path and revision.

Inspect `.tekton/` at the receiving Component's configured branch. Check the
PaC Repository configuration for centrally supplied PipelineRuns. Verify the
effective PR event and target-branch filters. Evaluate `on-cel-expression`
first when it is present. Set the ITS target branch to the branch that matches
both the receiving Component and the effective PR build. Verify the nudge PR
targets the same branch.

Verify that each Component's build and distribution repositories match the
complete pullspecs used by the module's nudge file. Do not infer a repository
from a variable name.

Stop when a Component, branch, repository, image key, or tenant cannot be
matched to evidence in the checked-out configuration.

## Step 2 — Configure nudge routes

Check the target tenant's effective Kustomization in `konflux-release-data`.
If it includes a `NudgeConfig`, add one route under `spec.nudges` for each
verified operand producer:

```yaml
- from:
    component: <operand-component>
  to:
    component: <module-operator-component>
```

If the effective tenant configuration has no `NudgeConfig`, add the receiving
module-operator Component's name to `spec.build-nudges-ref` on each verified
operand producer Component. Preserve existing entries and add the receiver
only once. Keep each producer-to-receiver route in a single routing mechanism.

```yaml
# On the operand producer Component
spec:
  build-nudges-ref:
    - <module-operator-component>
```

Edit the producer Component source selected by the tenant's Kustomization in
`konflux-release-data`. If `odh-konflux-central` maintains a copy of that
Component, synchronize the same entry in its matching CI or release manifest
under `gitops/`. Follow any documented generation workflow for those copies.

For either routing mechanism, verify that:

- both Components exist in the same intended tenant namespace;
- the source Component produces the image used by the related-image key;
- the receiving Component targets the module branch that contains the nudge
  file;
- source and target Component names are unique, and no duplicate route exists;
- existing Notebook, ODH operator, bundle, and shared routing remain unchanged.

## Step 3 — Configure Renovate matching

Give the receiving Component a dedicated Renovate ConfigMap, or update its
existing dedicated ConfigMap without removing inherited behavior.

Add or verify the Component annotation:

```yaml
metadata:
  annotations:
    build.appstudio.openshift.io/nudge_renovate_config_map: <module-operator>-l3-nudging
```

Use a repository-relative exact file match:

```yaml
data:
  fileMatch: '^release-nudge\.yaml$'
```

If the repository stores the file elsewhere, match that exact path and pass the
same path to the ITS. For example:

```yaml
data:
  fileMatch: '^build/release-nudge\.yaml$'
```

Check existing inherited settings before narrowing the match. Preserve other
nudge behavior and keep automatic merging disabled for the pilot unless the
user has explicitly approved a different policy. When a dry run or pilot nudge
is available, verify it updates the expected image keys and preserves the
Snapshot self-reference. A matching `fileMatch` is not proof of a working
nudge; report unavailable end-to-end verification as pending.

## Step 4 — Configure the integration test scenario

Use the ITS template with the module's verified PipelineRun. Set
`resourceKind: pipelinerun` and pin `revision` and `pathInRepo`. Replace
every placeholder with a confirmed value. Show the diffs before committing.
After approval, commit the shift-left Task first, if configured. Pin that SHA
and path in the PipelineRun, then commit the PipelineRun and pin its SHA in
both the active ITS and any mirror. If a pin is pending, defer rendering its
consumer. Verify:

- both resolver pins (ITS to PipelineRun and PipelineRun to Task, if
  configured) can fetch the exact SHA and `pathInRepo` from the repository;
- tenant and namespace;
- receiving Component;
- source repository and target branch;
- module PipelineRun path and revision;
- module definition path;
- optional module fixture path;
- names-only related-image template path;
- root nudge-file path;
- optional operand fixture/setup path;
- module namespace;
- approved ODH platform version;
- shift-left image, command, environment, and report path;
- resolver and credential parameters.

Map every ITS parameter to a parameter consumed by the selected PipelineRun.
A parameter declared by the ITS but ignored by the PipelineRun is a wiring
failure, not harmless configuration.

Scope the ITS to the receiving Component and enforce the PR event and target
branch in the pipeline before provisioning. Set the context to
`component_<Component.metadata.name>`—not a human-readable module name—and
pass the same Component value to the PipelineRun's `module-component`
parameter. `prepare` must validate the Snapshot Component against that value
before provisioning.

```yaml
contexts:
  - name: component_odh-model-registry-operator-ci
```

Component context may also match pushes, so verify that behavior against the
desired gate policy. Do not use operand producer Components as the primary
ITS context; wire producers through nudge routes so the receiving module
operator build is gated.

Start with an optional ITS while inputs and runtime evidence are incomplete.
Use a verified shift-left Task when available. For a documented core-only
pilot, omit the Task, keep the ITS optional, and report the missing functional
coverage.

After both suites, artifact reporting, and cleanup pass on the pilot:

```yaml
metadata:
  annotations:
    test.appstudio.openshift.io/optional: "false"
```

Require the resulting GitHub check only after confirming on the actual target
branch that failures in both core TCK and shift-left block the intended merge.

## Step 5 — Synchronize central GitOps copies

Compare the reviewed tenant resources with the matching resources under
`odh-konflux-central/gitops/`.

Mirror only the resources relevant to the module that the central repository
maintains. Compare producer identity and image repository before copying routes;
correct relevant drift against the active tenant source, not unrelated entries:

- active `NudgeConfig` routes, where the central repository mirrors them;
- producer Component `spec.build-nudges-ref` entries when using the fallback;
- receiving Components in the appropriate CI or release component file;
- matching Renovate ConfigMaps and Component annotations;
- ITS resources in the central integration-test-scenario file.

Include any PipelineRun changes under `integration-tests/<module>/` in the
central PR.

Keep these concepts distinct:

- committed names-only `related-images.yaml`;
- workspace-generated resolved image values;
- module-owned `release-nudge.yaml`;
- the active tenant route, expressed as `NudgeConfig` or
  `spec.build-nudges-ref`;
- GitOps mirrors of those routes.

If central already mirrors the module's nudge file, refresh it from the exact
candidate module revision and preserve its current path. Follow any documented
generation workflow instead of editing generated files by hand.

Compare the affected Component fields, branch, image repositories, Renovate
file match, ITS parameters, and PipelineRun revision across repositories before
submission.

## Local validation checklist

Before asking to publish, validate locally as far as repository access permits:

- YAML parses in every changed file;
- Kustomize renders the affected tenant resources;
- referenced Components, ConfigMaps, and PipelineRuns exist in the selected
  repository revision;
- rendered nudge routes are unique, point from the intended producers to the
  receiving operator, and agree across the tenant manifests and their mirrors;
- Renovate `fileMatch` matches the actual nudge-file path;
- ITS parameters exactly match the PipelineRun contract;
- the PipelineRun passes Tekton admission validation;
- all Platform Tools tasks use
  `quay.io/stobin/odh-platform-tools:0.3.0`;
- the module repository contains the reviewed definition and names-only image
  contract;
- the shift-left image and report contract are complete, or the ITS is
  explicitly optional core-only;
- the module PipelineRun's cleanup and HCP ownership checks are present.

Report validation that could not run because internal access, admission, or
cluster credentials were unavailable. Do not convert an unavailable check into
an assumption.

## Publication checklist

Show the user the proposed changes grouped by repository, including:

- repository and base branch;
- files changed;
- source revisions and image digests;
- validation commands and results;
- unresolved dependencies;
- whether the ITS remains optional;
- whether any module PipelineRun or GitOps resource changes are included.

Confirm which actions the user has approved: commit, publish reviews, and
activate are separate. After approval to publish, push the topic branches and
open the module PR, central PR, and release-data MR as appropriate. Cross-link
the reviews. Land module inputs and make the PipelineRun reachable before
merging tenant wiring. If a squash or rebase changes a pinned commit, update
its consumers in order: the PipelineRun for a Task pin, then both ITS copies
for the PipelineRun pin. Regenerate the active tenant manifest before
activation.

If push or MR access is missing, preserve the local changes and report exactly
which repository could not be published. Do not abandon or silently discard the
prepared diff.

## Common configuration failures

- Nudge source and target Components are in different tenant namespaces.
- The target branch is not the branch assumed by the ITS.
- Renovate matches a file path different from the path used by the pipeline.
- The ITS passes parameters that the module PipelineRun does not consume.
- The PipelineRun revision differs between the ITS and the reviewed central PR.
- The module's names-only related-image contract is confused with resolved
  nudge values.
- A core-only pilot is accidentally made required before shift-left coverage
  exists.
- A GitOps mirror is edited even though another repository owns generation.

## Limitations and maintenance

Konflux wiring can be statically validated, but it does not prove that the
actual tenant admission, HCP provisioning, image pulls, nudge controller,
Renovate update, or GitHub required check behaves correctly. A pilot run and
post-merge observation are required before treating the gate as operational.

Re-check this reference when tenant layout, Component APIs, NudgeConfig,
Renovate annotations, ITS schema, or central GitOps generation changes.

- [Konflux component nudges](https://konflux-ci.dev/docs/building/component-nudges/)
- [Konflux custom integration tests](https://konflux-ci.dev/docs/testing/integration/creating/)
- [Module PipelineRun](shared-pipeline.md)
- [Platform Tools verification](platform-tools.md)
