# Module L3 PipelineRun

Use this reference after the module has passed Platform Tools validation.

- Render [the template](../templates/module-l3-pipelinerun.yaml.tmpl) in
  `odh-konflux-central` at
  `integration-tests/<module>/l3-fresh-install-pipelinerun.yaml`.
- Reuse approved HCP provisioning tasks and reporting StepActions.
- Fill every TaskSpec. Use the Model Registry PoC's Snapshot validation,
  source checkout, and finalizers as references. Adapt Component, branch,
  paths, and credentials to the target tenant.
- Point the module's ITS to its PipelineRun path and pinned commit. Pass
  verified paths, image inputs, and module-specific setup through parameters.

Use this exact Platform Tools image in `prepare`, `deploy-module`, `core-tck`,
and any other task that invokes the CLI:

```text
quay.io/stobin/odh-platform-tools:0.3.0
```

## Pipeline ownership and scope

The module PipelineRun owns:

- Snapshot and candidate-revision verification;
- Platform Tools lint and deployment;
- HCP provisioning and claim ownership;
- generic module TCK execution;
- standard report and diagnostic collection;
- ordered module and HCP cleanup.

The module repository owns:

- `module.yaml` and `instance.yaml`;
- the names-only `related-images.yaml` contract;
- `release-nudge.yaml` values at the candidate revision;
- optional operand fixtures and setup;
- shift-left image, command, environment, credentials, and report contract;
- module-specific operand cleanup.

Verify module-specific setup and cleanup against that module's install and
test contract.

## Task and parameter contract

The ITS and module PipelineRun must use the same parameter names and paths.
Verify the mapping before publishing either resource.

| Task | Main inputs | Required outputs or checks | Failure behavior |
|---|---|---|---|
| `prepare` | Snapshot, Component, target branch, source revision, config paths | Exact candidate checkout, image map, related-image coverage, verified operator image | Stop before HCP provisioning |
| `deploy-module` | Definition, nudge file, related-image contract, operator image, pull secret, optional `instance.yaml` | Running controller, handshake ConfigMap, and module instance when supplied | Preserve failure and enter cleanup/reporting |
| `core-tck` | Running module and the deployed instance, approved platform version | Generic TCK JUnit and diagnostics without owning instance cleanup | Shift-left must not run unless the base TCK passes |
| `shift-left` | Live module instance created by deploy, operand state, kubeconfig, test image, command, credentials | Functional-test JUnit at the configured path | Fail the check if configured image or report is missing |
| `collect-and-reclaim` | Reports, diagnostics, current PipelineRun UID, HCP claim, per-task statuses | Published artifacts, ordered cleanup, owned claim reclaimed | Report every post-provisioning failure, not only a failed deploy; never reclaim an unowned claim |
| `report-without-hcp` | Trusted PR metadata and preparation status | Failure status and available preparation diagnostics | Must not require kubeconfig or cluster state |

Keep HCP profile, service account, registry credentials, artifact handling, and
reporting credentials in trusted shared configuration. Do not pass secrets as
ordinary module parameters.

## Pipeline graph

The dependency order must be explicit. Tekton `finally` tasks can run in
parallel, so dependent cleanup must be in one ordered task or connected with
explicit `runAfter` relationships.

```mermaid
flowchart TD
    A[Prepare and lint] --> B[Provision HCP]
    B --> C[Deploy module and optional instance]
    C --> D[Existing-instance core TCK]
    D --> E[Wait for Ready and set up operands]
    E --> F[Shift-left]
    F --> G[Collect reports and diagnostics]
    G --> H[Delete operands and generated data]
    H --> I[Module undeploy deletes instance]
    I --> J[Reclaim HCP]
```

If shift-left is intentionally absent, the pipeline may stop after the
base TCK and its reporting/cleanup. The ITS must remain optional and report
that functional coverage is missing.

## Step 1 — Prepare the candidate

`prepare` must:

1. Verify the event, target branch, receiving Component against the ITS
   `module-component` parameter, source repository, and Snapshot entry.
2. Check out the exact revision represented by the candidate image.
3. Verify the module definition, `instance.yaml`, related-image contract,
   nudge path, and any module-owned operand fixture used by the pipeline exist
   at that revision. Resolve the shift-left Task from its separate pin.
4. Run:

   ```bash
   odh-platform-tools module lint \
     --config-dir <config-dir> \
     --nudge-file <repo-root>/release-nudge.yaml \
     --related-images-file <config-dir>/related-images.yaml
   ```

5. Confirm the candidate operator image is digest-pinned and matches the image
   token in the definition.
6. Use `quay.io/stobin/odh-platform-tools:0.3.0` for all Platform Tools
   invocations.

The committed `related-images.yaml` remains names-only. If a later task needs
resolved values, create a workspace-only file from the same nudge map and
record that it is derived state. Create `repo/` and `reports/` in the shared
workspace before returning `run-l3=true`.

Stop before HCP provisioning when Component, branch, source revision, image
repository, image digest, or configuration paths do not agree.

## Step 2 — Provision and deploy

Reuse the approved ODH HCP provisioning task and the defaults from
[`odh-konflux-central`](https://github.com/opendatahub-io/odh-konflux-central/blob/main/integration-tests/template/pr-its-pipelinerun.yaml).
Override the PipelineRun parameters through the ITS only when the target
tenant uses different approved settings.

- `cluster-profile` defaults to `aws-konflux-prod`.
- `ocp-version` defaults to `4.22`.
- `compute-node-type` defaults to `m5.2xlarge` and `hypershift-node-count` to `3`.
- `hosted-management-cluster` defaults to `hosted-mgmt2`.
- `hcp-timeout` defaults to `1h`.

Before deployment, verify:

- the kubeconfig belongs to the current HCP claim;
- the namespace is available and intended for this run;
- the pull secret can access the operator and operand images;
- the Platform Tools image is `quay.io/stobin/odh-platform-tools:0.3.0`;
- the ODH platform version is an approved parameter, not the OpenShift release;
- the module definition and nudge files come from the candidate revision.

Run deployment with the candidate operator image and raw nudge values:

```bash
odh-platform-tools module deploy \
  --config-dir <config-dir> \
  --nudge-file <repo-root>/release-nudge.yaml \
  --platform-version <approved-version> \
  --wait
```

Platform Tools resolves related-image names to nudge values and places them on
the rendered Deployment as related-image environment variables. When
`instance.yaml` is supplied through `--config-dir` or `--instance`, deploy also
applies the module CR after the controller package. If no instance is supplied,
deploy retains controller-only behavior.

If the module installs a child operator but does not create the application
operand, keep operand setup as a separate task. Do not claim deployment success
until the controller, handshake ConfigMap, and supplied module instance have
been verified.

### Controller image binding

Choose the binding during discovery from the reviewed definition and rendered
Deployment. Require a verified Snapshot digest, match `related-images.yaml`
against `spec.relatedImages`, and represent the runtime controller image as a
whole `{{VARIABLE}}` token.

- **Related-image key.** When the parent handler and rendered source define a
  controller related-image key, have `prepare` emit that key as
  `operator-image-key`, declare it in the names-only contract, and require its
  nudge self-reference. Resolve the self-reference to the Snapshot digest.
  Verify the Deployment's container image and injected environment value
  against that digest before TCK.
- **Controller-only token.** When no controller related-image contract exists,
  use a stable token such as `{{OPERATOR_IMAGE}}`. Have `prepare` emit
  `OPERATOR_IMAGE`, and if the reviewed definition contains a literal image,
  normalize only the workspace copy to the token before resolution. Do not add
  `OPERATOR_IMAGE` to the committed names-only related-image file. Supply the
  verified Snapshot digest through a workspace-only resolved image file or the
  process environment; Platform Tools uses it for the controller container
  image without injecting a related-image environment variable.

`resolve-related-images` must emit a workspace-only image file containing every
declared related image plus the controller token. When the controller token is
also a declared related image, require its nudge self-reference. When it is
controller-only, add the Snapshot digest directly to the workspace file. Deploy
and core TCK must use that same runtime definition. Verify the live controller
image against the Snapshot digest before TCK; verify the matching environment
variable only when the controller token appears in `spec.relatedImages`.

Keep resolving all declared operand keys to digest pins in both modes. With
no declared related images, the nudge map may be an empty object. If the
controller binding cannot be verified, stop before provisioning. Set
`reflective-child-targets` for child Deployments that reuse the candidate image.

Do not invent a controller related-image key. A `{{RELATED_IMAGE_...}}` token
is valid only when the reviewed parent handler and rendered source define that
key and the controller Deployment consumes it. A controller-only
`{{OPERATOR_IMAGE}}` token is not a related image and must not be added to the
names-only contract merely to make the file uniform.

## Step 3 — Run the generic core TCK

When deploy applies a fixture, set `module-fixture-path` and use the
template's `wait-for-module-instance` step. Read the kind, version, group, and
singleton name from the checked-out definition. Wait up to two minutes for
`Ready=True`, `ProvisioningSucceeded=True`, phase `Ready`, and the current
observed generation. Log the last observed conditions on timeout. Budget the
wait inside the core TCK task timeout.

Run the generic TCK against the instance created by deploy and write a JUnit
report. Use the definition path explicitly so `module test` does not discover
`instance.yaml` and switch to test-owned mode:

```bash
odh-platform-tools module test \
  --config <config-dir>/module.yaml \
  --related-images-file <config-dir>/.resolved-related-images.yaml \
  --expected-platform-version <approved-version> \
  --junit-output <report-dir>/core-tck.xml
```

This is existing-instance mode. The TCK checks deployment fidelity, expected
image bindings, platform version, readiness, and fixture behavior without
creating or deleting the module CR. The base TCK must pass before the pipeline
starts the shift-left phase; the same deployed instance remains available to
shift-left. If deploy was intentionally run without an instance, use
`module test --instance <instance.yaml>` instead for a temporary self-cleaning
TCK fixture.

The task must fail when:

- the operator image cannot be pulled or does not match the candidate digest;
- the module does not become Ready within the configured bound;
- expected related-image environment variables are absent or incorrect;
- the expected platform version is not observed;
- the JUnit report cannot be written.

## Step 4 — Run the optional shift-left test

Render [the standalone Task template](../templates/shift-left-task.yaml.tmpl)
as `integration-tests/<module>/shift-left-task.yaml`. The module team owns the
suite and its fixture. Reference the Task with a Git `taskRef` pinned to a
reviewed commit, with `runAfter: [core-tck]`, the PR eligibility guard, and an
explicit timeout. Use the same HCP and Ready module instance; do not create a
second PipelineRun or module CR. Fit both tests and cleanup within the lease.

Pass the HCP credentials Secret and `test-reports` workspace to the Task.
Keep cluster provisioning, final reporting, and fallback cleanup in the
PipelineRun. Do not resolve the credentialed Task from the PR under test.

Before activation, verify:

- the image digest and supported architecture. For an approved floating
  channel, set `imagePullPolicy: Always` and record the runtime image digest;
- entrypoint and required command or arguments. Set `command` and `args`
  explicitly if the image defaults do not run the suite;
- the mounted `KUBECONFIG`, `MODULE_NAMESPACE`, and any additional inputs;
- credentials and pull secrets;
- expected module and operand fixtures;
- external object storage, OCI registry, Route, or internet dependencies;
- a nonzero exit code on failure and JUnit at `$ARTIFACT_DIR/junit.xml`.

The shift-left task must use the same HCP cluster and preserve the module
fixture when the test expects an existing installation. Apply and wait for any
operand fixture before invoking the image. Fail the task if a configured image
cannot be pulled, the command fails, or the configured JUnit file is absent.

Do not assume the image entrypoint is portable. Read the recipe as well as the
image's command: a test-only target can still require resources or external
services from its setup targets. A standalone smoke may use the same image
with an explicit command, a minimal operand fixture, and no full product
install. Report it as a smoke, not the full suite. Never let PR content select
a runner that receives the cluster kubeconfig.

## Step 5 — Collect reports and reclaim resources

- Use one per-run PVC for `repo/` and `reports/`. Start with `1Gi` and
  size it from pilot usage. Bind `reports/` as `test-reports` for shift-left
  and the finalizer. Keep each task to one PVC-backed workspace for Tekton
  workspace co-scheduling.
- Verify the generated PipelineRun retains
  `tekton.dev/auto-cleanup-pvc: "true"` and that the tenant supports it.
  Otherwise, verify PipelineRun pruning deletes the workspace claim.
- Declare the finalizer's `diagnostics` workspace in its TaskSpec. Use
  `$(workspaces.diagnostics.path)` for must-gather, staged reports, and archive
  scratch. The template binds a 256 MiB disk-backed `emptyDir`. Keep capture
  timeouts and per-pod log limits. Pass `module-namespace` to any collector
  that reads namespaced pods, events, or logs. Reserve time in the finally
  budget for module teardown and claim deletion after collection.
- Check the tenant's effective memory and ephemeral-storage limits. Set step
  `computeResources` for collection, test, or publishing steps when tenant
  defaults do not bound them. Size overrides from pilot usage.

### Reporting gates

`collect-reclaim-and-report` is already guarded on
`$(tasks.provision-hcp.status) in [Succeeded]`, so it and its reporter steps
only run when a cluster exists. Inside that task, gate each collector on the
pipeline result, never on one task:

- Run the rollout capture and must-gather when `$(tasks.status)` is `Failed`:
  bind a `pipeline-status` parameter to `$(tasks.status)` and start each
  collector step with `[[ "$PIPELINE_STATUS" == Failed ]] || exit 0`.
- Do not widen the guard to `Completed`. That value means every task finished
  without failing but at least one was skipped by a `when` guard, which is
  exactly how an unconfigured optional suite such as shift-left looks on a
  green run. Widening the guard would run a full capture on every successful
  pipeline of a module that has no shift-left suite.
- Do not gate on `$(tasks.deploy-module.status)` alone. A successful deploy
  followed by a failing core TCK, shift-left run, readiness wait, operand
  setup, or any other task after provisioning must still be reported.
- A task that never started because an earlier task failed needs no separate
  check: the failed task makes the aggregate `Failed`, so the guard still fires
  when the module was not deployed or the core TCK never ran.
- `$(tasks.status)` is available only in `finally`. It aggregates the `tasks`
  section (`Succeeded`, `Failed`, `Completed`, `None`) and ignores `finally`
  tasks. `Succeeded` is the only fully green value; `None` means no task ran.
- Pass the per-task statuses the reporters mention (`deploy-module`,
  `core-tck`, `shift-left`) as parameters, declare them in the TaskSpec, and
  log them beside the aggregate so the log names the task that broke. A task
  skipped by `when` reports `None`.
  For a core-only render, omit `shift-left` and set `shift-left-status`
  to the literal `"None"` to avoid a dangling Tekton reference.
- Keep each reporter `onError: continue` and bound it with a step timeout.
- Check that the module Deployment exists before describing it. A failure
  before deploy creates nothing, so say so explicitly instead of exiting
  silently.

### Cluster-side capture

Must-gather alone does not explain a module that never rolled out. While HCP is
reachable, also render a bounded, namespace-scoped view derived from the
checked-out definition:

- the controller Deployment: `generation` against `observedGeneration`, replica
  and available-replica counts, container images, `imagePullSecrets` names, and
  `status.conditions`;
- its ReplicaSets and the newest pods of the controller and of each operand:
  phase, conditions, and per-container `ready`, `restartCount`, `state`, and
  `lastState`;
- container logs for those pods from the controller and operand containers,
  plus `--previous` when a container restarted;
- namespace events for objects named after the module or its controller;
- the handshake ConfigMap the controller reads;
- the module CR and any operand the module or its child controller creates —
  discover them from the module definition and the module CR's owner
  references, not only from the pipeline-supplied fixture: existence,
  `status.phase`, and `status.conditions`, including the condition that gates
  readiness.

Keep the rendering bounded: last few pods, tail and byte limits, last events.
Name Secrets instead of printing their data.

Before cleanup, read `core-tck/results.json` from the reports workspace when
present. Log the case name, ID, and message for each failed or errored check.
Limit the output to 25 lines and 400 characters per message. Keep the JUnit
summary when the JSON report is unavailable.

Preserve the first meaningful failure status while collecting:

- core TCK JUnit;
- shift-left JUnit, when configured;
- module diagnostics;
- OpenShift must-gather when HCP is reachable;
- preparation and validation logs;
- the private artifact reference after upload.

### Teardown order

Cleanup must follow ownership and dependency order:

| Resource | Created by | Cleanup owner | Order |
|---|---|---|---:|
| Operand CRs and test data | Module-specific setup | Module pipeline task | 1 |
| Generated PVCs | Operand operator | Module pipeline task | 2 |
| Module instance | Platform Tools deploy with `instance.yaml` | `module undeploy` | 3 |
| Module Deployment and handshake resources | Platform Tools or test setup | `module undeploy` for managed resources; module task for compatibility ConfigMaps | 4 |
| HCP claim | Provisioning task | Reclamation task | 5 |

Compare the post-run inventory with preflight. Check generated PVs, supporting
and tooling CRDs, compatibility ConfigMaps, and namespaces as well as the
primary module. `module undeploy` may leave some of these behind. Remove only
resources proven to be created by the run and verify their absence.

Use bounded waits for module and operand finalizers. Remove a finalizer only
from a test-owned object and only after the bounded wait has expired. Verify
HCP claim ownership against the current PipelineRun UID before reclamation.
Never reclaim a claim that cannot be proven to belong to this run.

If provisioning fails after creating a claim, `reclaim-after-provision-failure`
finds claims in the run's namespace by owner UID. It uses tenant credentials
and works without provisioning results or an HCP kubeconfig. Keep the claim's
PipelineRun owner reference for cleanup when the run is pruned.

Keep early-failure reporting independent of HCP cleanup. Use trusted PR
metadata and report the preparation failure without kubeconfig.

## Reporting and status sharing

Use Konflux task logs for both normal and pre-HCP results. When the tenant
provides approved private OCI storage, pin the reviewed publisher image by
digest. For optional PR comments, verify the shared StepAction’s credential
contract, bind the existing credential to the trusted reporting task, and
verify that the PR head still matches. Keep the pre-HCP reporter independent
of the HCP kubeconfig.

Publish reports before HCP reclamation. If both suites run, either publish both
JUnit files separately or create a combined input explicitly; do not silently
pass one report as if it represented both suites.

The Konflux check remains the source of truth when artifact publication or
commenting is unavailable.

## Model Registry example

The Model Registry PoC demonstrates one possible shape: a module installs a
child operator, the child operator does not automatically create an application
operand, and the pipeline creates a separate operand fixture before running a
functional image.

Reuse only the lifecycle pattern. Do not copy its resource names, namespaces,
Routes, PVCs, test exclusions, or service assumptions. For another module,
verify whether the module creates its operand, what fixture it requires, and
which resources it owns during cleanup.

## Validation checklist

Before enabling an ITS, verify:

- the rendered PipelineRun passes Tekton admission;
- every TaskSpec is a mapping and no placeholder tokens remain;
- all ITS parameters map to consumed PipelineRun parameters;
- `quay.io/stobin/odh-platform-tools:0.3.0` is used consistently;
- image-pull secrets are actually mounted or passed to every required task;
- the candidate revision and image digest are checked against the Snapshot;
- core TCK uses the intended fixture lifecycle;
- shift-left uses the intended existing-instance lifecycle;
- report files are checked for existence;
- core TCK and any enabled shift-left task have explicit timeouts that fit the
  HCP lease, with time reserved for cleanup;
- cleanup is ordered and bounded;
- each task binds at most one PVC-backed workspace, and the per-run PVC
  disappears after completion or pruning;
- HCP reclamation checks claim ownership and handles a failed provisioning
  task that already created a claim;
- every failure after HCP provisioning triggers the rollout capture and
  must-gather, including failures in core TCK, shift-left, readiness waits, or
  operand setup—not only a failed `deploy-module`;
- the cluster-side capture covers controller Deployment state, the module CR and
  operand conditions, pod and previous-container logs, and events; it names
  Secrets without printing their payloads and stays within the finally budget;
- a green run, and a run whose only "loss" is a task skipped by `when`, starts
  neither the rollout capture nor must-gather;
- the early-failure reporting path works without HCP.

## Limitations

A rendered PipelineRun does not prove that task images, StepActions, HCP
profiles, credentials, or external services are available. Static Tekton
validation does not prove image-pull-secret wiring or finalizer cleanup. Run a
pilot on an authorized disposable HCP cluster before making the ITS required.

## Maintenance and references

Keep reusable behavior in shared Tasks and StepActions. Keep module-specific
setup in the module PipelineRun or module-owned setup steps. Re-check this
reference when the Platform Tools CLI, HCP provisioning contract, or reporting
StepActions change.

- [Platform Tools verification](platform-tools.md)
- [Konflux wiring](konflux-wiring.md)
- [Model Registry Snapshot and reporting PoC](https://github.com/AjayJagan/model-registry-operator/blob/c4f8b5779f1f2a50559fd006d7ab7ba78f880c69/ci/boring-builds-poc/l3-pipelinerun.yaml)
- [ODH PR ITS template](https://github.com/opendatahub-io/odh-konflux-central/blob/main/integration-tests/template/pr-its-pipelinerun.yaml)
- [Model Registry PoC pipeline](https://github.com/StevenTobin/model-registry-operator-bb/blob/fbb5f33ff3ca2def3fb309631df4363424495976/ci/boring-builds-poc/l3-pipelinerun.yaml)
- [Konflux component nudges](https://konflux-ci.dev/docs/building/component-nudges/)
- [Konflux ephemeral cluster cleanup](https://konflux-ci.dev/docs/testing/integration/third-parties/openshift-ci/#task-deprovision-ephemeral-cluster)
- [Tekton workspace PVC cleanup](https://tekton.dev/docs/pipelines/affinityassistants/#pvc-auto-cleanup-for-workspaces-mode)
- [Konflux compute resource overrides](https://konflux-ci.dev/docs/building/overriding-compute-resources/)
