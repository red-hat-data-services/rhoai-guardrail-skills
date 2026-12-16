# Verify the module with Platform Tools

Use Platform Tools to validate the module before adding Konflux orchestration.
This reference expands Steps 1–3 of `SKILL.md`; it does not replace the
checkpoints or authorization boundaries there.

Use this exact Platform Tools image for local rehearsal and every pipeline task:

```text
quay.io/stobin/odh-platform-tools:0.3.0
```

Do not substitute a locally built, forked, or mutable runner image for this
workflow. Operator, operand, and shift-left images remain separate inputs and
must follow the image policy in `SKILL.md`.

## Artifact contract

The normal module configuration layout is:

| File | Owner | Contains resolved image values? | Purpose |
|---|---|---:|---|
| `<config-dir>/module.yaml` | Generated, then reviewed by the module owner | May contain deployment fallbacks | `PlatformModuleDefinition` consumed by Platform Tools |
| `<config-dir>/instance.yaml` | Module owner | No image map unless the API requires one | Module CR applied by deploy, or fixture supplied to a test-owned TCK |
| `<config-dir>/related-images.yaml` | Human maintained | **No**; names only | Expected related-image contract |
| `<repo-root>/release-nudge.yaml` | Release/nudge flow | **Yes** | Current digest-pinned values for expected image names |

`related-images.yaml` is not generated from `release-nudge.yaml`. The module
owner maintains the expected names; the nudge flow maintains their values. A
pipeline may create a temporary populated values file in its workspace, but it
must not replace the committed names-only contract.

| Invocation | Image files |
|---|---|
| `module lint` | Flat, resolved image map via `--nudge-file` **and** names-only list via `--related-images-file` |
| `module deploy` | Same pair as lint, or a resolved `relatedImages: [{name, value}]` list via `--related-images-file` alone |
| `module test` | Resolved `relatedImages: [{name, value}]` list via `--related-images-file`, not the flat map |

Generate both resolved forms from the same inputs. Before provisioning,
check that all declared names and the controller token have the expected
nonempty digest values, and lint with both files. Keep resolved files in the
workspace only.

## Image provenance and validation

Make a reasonable effort to discover all expected images by cross-checking the
parent ODH handler, rendered Deployment environment, module definition, and
release configuration. The module owner must review and confirm that the
resulting names-only `related-images.yaml` is complete and correct before the
L3 gate is activated.

For each discovered key, record enough evidence for that review:

- related-image name and where it was found;
- resolved pullspec or nudge entry, when available;
- producing Component or release source, when known;
- unresolved, optional, or product-specific status;
- any disagreement between the handler, rendered manifests, and release data.

Full build provenance, registry authentication, pullability, and runtime
verification are valuable when available, but they are not prerequisites for
the agent's discovery pass. Surface missing or uncertain information instead of
silently filling it in. The human owner remains responsible for validating that
the names and values are the intended module contract.

Extra entries in `release-nudge.yaml` are allowed. Every name in the human-
maintained `related-images.yaml` must have a nonempty corresponding nudge
value before an active L3 gate is enabled.

## Step 1 — Discover the module inputs

Inspect the module's deployment documentation, parent ODH handler, chart or
Kustomize overlay, CRDs, and rendered manifests. Establish evidence for:

- primary module GVK and singleton name;
- controller Deployment, container, and init-container name;
- controller image token and related-image environment variables;
- chart/Kustomize resource names and required values;
- release-handshake ConfigMap name and the controller read path;
- module and operand namespaces;
- whether the module creates its operand or only installs a child operator;
- module fixture and operand fixture ownership;
- expected ODH platform version.

### Use the ODH module handler as a cross-check

When the ODH Operator source is available, inspect the matching revision under
[`internal/controller/modules`](https://github.com/opendatahub-io/opendatahub-operator/tree/main/internal/controller/modules).
Find the module registration and its handler rather than relying only on the
module repository's chart. The registration and handler can increase confidence
about:

- the module definition/GVK and singleton identity;
- the expected Deployment and resource naming;
- the module-specific configuration or handshake ConfigMap;
- `RELATED_IMAGE_*` keys projected into the controller Deployment;
- module and application namespace behavior;
- whether the parent creates a module fixture or only installs the operator.

Record the handler path and source revision in the discovery notes. Confirm
handler findings against the rendered Deployment, module source, and generated
`module.yaml`: the parent handler is valuable integration evidence, but it is
not a substitute for checking the resources actually rendered by the candidate
module revision. If the handler and candidate source disagree, stop and report
the conflict instead of choosing the values that make generation pass.

Use the parent handler and rendered Deployment together. Imports, RBAC, and
comments are leads; the deployed resource and controller read path are the
contract. If sources disagree, stop and report the conflict.

A bootstrap render may be written to scratch for discovery. Do not treat it as
the authored `module.yaml`.

## Step 2 — Create the names-only related-image contract

Create `<config-dir>/related-images.yaml` **before** final generation. The
Platform Tools generator needs the expected related-image names, and generation
can fail when that contract is missing or incomplete.

1. Start with canonical `RELATED_IMAGE_*` operand keys from the parent handler.
2. Confirm each key against the rendered controller Deployment.
3. Remove duplicates.
4. Decide explicitly how optional and product-specific keys are handled.
5. Bind the controller image through a whole image-source token. For a real
   controller related-image key, declare that key and seed its nudge value as
   a quoted self-reference such as `"{{RELATED_IMAGE_CONTROLLER}}"`. Without
   a controller related-image contract, use a controller-only token such as
   `{{OPERATOR_IMAGE}}`, supply the Snapshot digest at deploy time, and keep
   that token out of the names-only related-image file.
6. Write names only:

   ```yaml
   relatedImages:
     - name: RELATED_IMAGE_EXAMPLE
     - name: RELATED_IMAGE_OTHER
   ```

7. Parse the file and verify that every name is nonempty and unique.

Do not add resolved values to this file. Do not commit changes unless the user
has approved repository changes.

If the parent handler, rendered manifests, and release configuration disagree,
stop and ask. Do not choose a list merely because it makes generation pass.

### Seed the initial nudge file

If the module has no `release-nudge.yaml`, use a pinned parent ODH Operator
revision for the intended release. Record its `manifests-config.yaml` revision
and the selected platform. Run the
[seed script](../scripts/seed-release-nudge.py) with Python 3 and PyYAML:

```bash
python3 <skill-dir>/scripts/seed-release-nudge.py \
  <operator-checkout>/manifests-config.yaml <config-dir>/related-images.yaml \
  <repo-root>/release-nudge.yaml --platform odh
```

The script matches the names-only contract to `imageOverrides` and combines
each selected platform's `base` and `digest`. For missing pins, verify the
image references in the selected overlay's `params.env` against the rendered
Deployment and the intended release channel. Pass `--params-env <path>` once
those references are approved. The script uses Skopeo to resolve each missing
key's exact tag or digest and reports the source reference and resulting pin.

If a key is still missing, get its digest from approved release inputs.
With `--snapshot-image-key <controller-key>`, the seed script writes the
self-reference for that declared key. All other keys require a digest pin.
The seed is JSON-compatible YAML so the pipeline can read it with `jq`. Check
pullability in the intended registry, then run the Step 4 checks. Konflux
nudges maintain the file after the initial seed.

## Step 3 — Generate `module.yaml`

If the install source renders multiple CRDs, follow
[Sources with multiple CRDs](#sources-with-multiple-crds).

Generate from the real Helm chart or Kustomize source after the names-only
contract exists:

```bash
odh-platform-tools module generate <install-source> \
  --init-container <verified-init-container-name> \
  --related-images-file <config-dir>/related-images.yaml \
  --output <config-dir>/module.yaml
```

Use `--init-container` when the controller Deployment has multiple init
containers. Pass chart values needed to match the parent handler's resource
names. For example, a chart whose default `odh-` prefix differs from the
parent operator's contract may require:

```bash
--values namePrefix=
```

Review the generated definition before continuing:

- its definition name matches the controller's handshake ConfigMap naming and
  read path, unless an approved test-only compatibility ConfigMap is used;
- the controller image is a complete `{{RELATED_IMAGE_...}}` token for the
  related-image binding, or a literal field that can be set to the Snapshot
  digest in the per-run definition for the direct binding;
- related-image names match the reviewed parent-handler contract;
- `spec.deploy.imageValues` are understood as fallbacks, not as a replacement
  for nudge-driven values;
- the generated resources include the expected Deployment and init container.

Create or validate `instance.yaml` as exactly one cluster-scoped object with
the same GVK and name as the module definition when the TCK owns the fixture.
If the module installs a child operator but does not create the application
operand, define separate operand setup and cleanup instead.

If the parent and controller use different handshake ConfigMap names, keep the
parent module identity. With approval, create the compatibility ConfigMap in
the disposable application namespace before applying the instance. Use the
same platform version for both ConfigMaps, keep the TCK platform-version
assertion, and remove the compatibility resource during teardown. Record that
the rehearsal does not validate the production handshake.

### Sources with multiple CRDs

`module generate` requires one CRD. When the source renders multiple CRDs,
match the primary group, version, and kind from the parent ODH handler to
exactly one rendered CRD that serves that version. Stop and report the
evidence if the match cannot be verified.

Author or reuse `module.yaml` with the matched API in `spec.instance.type`
and the handler's singleton name in `spec.instance.name`. Use the review
checks above for the rest of the definition. Keep all supporting CRDs in
the original install source and lint the full bundle in Step 4.

For Model Registry, use `AIHub/default-aihub` and keep `Catalog` in the
`config/overlays/aihub` bundle.

## Step 4 — Run offline validation

Run both-file validation before any cluster work:

```bash
odh-platform-tools module lint \
  --config-dir <config-dir> \
  --nudge-file <repo-root>/release-nudge.yaml \
  --related-images-file <config-dir>/related-images.yaml
```

When the source nudge contains a self-reference, lint the generated resolved
nudge file. Every active related-image key must have a real digest by then.
If only one image file is supplied, Platform Tools continues linting and reports
that image checking was skipped. That behavior is useful for partial local
work, but an active L3 gate must provide both files.

Record the exact command and result, including:

- source revision;
- Platform Tools image;
- definition, fixture, related-image, and nudge paths;
- controller and operand image provenance;
- digest and pullability checks;
- render, YAML, schema, and lint results;
- unresolved inputs.

## Step 5 — Rehearse deployment and tests

Only use a user-authorized disposable OpenShift or HCP cluster for runtime
rehearsal. Verify the context, namespace, pull access, and deployer permissions
before mutation. Record existing namespaces and cluster-scoped resources before
deploy; use the inventory to detect collisions and distinguish test-created
resources during cleanup.

A standalone rehearsal can use an approved published operator digest when
there is no PR Snapshot. Record it as a baseline, not evidence that a candidate
PR image or the Konflux PipelineRun works.

The normal sequence is:

```text
module lint
→ module deploy --config-dir <config-dir> \
    --nudge-file <workspace>/resolved-nudge.yaml \
    --related-images-file <config-dir>/related-images.yaml \
    --platform-version <approved-version> --wait
→ module test --config <config-dir>/module.yaml \
    --related-images-file <workspace>/resolved-related-images.yaml
→ verify the deployed module instance is Ready
→ apply and wait for operand fixture/setup when required
→ run shift-left test when configured
→ collect JUnit and diagnostics
→ delete operands, generated data, and PVCs
→ module undeploy
→ verify cleanup
```

`module deploy` resolves image-source tokens from the process environment,
a deploy-time image file, and saved definition values. Supply a workspace-only
resolved image file containing the verified controller image plus every
declared related image. Platform Tools injects names listed in
`spec.relatedImages` as controller environment variables; a controller-only
token such as `OPERATOR_IMAGE` controls the controller container image without
creating a related-image environment variable. When an instance file is
supplied explicitly or discovered by `--config-dir`, deploy also applies that
module CR after the controller package. Do not rewrite the committed
names-only file.

For a controller-only binding, the reviewed runtime definition contains:

```yaml
spec:
  controller:
    deployment:
      container:
        image: "{{OPERATOR_IMAGE}}"
```

The workspace-only image file contains `OPERATOR_IMAGE` with the verified
Snapshot digest and every declared related image with its nudge digest.

For the platform-simulation path, run the base TCK without `--instance` and
pass the definition explicitly:

```bash
odh-platform-tools module test \
  --config <config-dir>/module.yaml \
  --related-images-file <workspace>/resolved-related-images.yaml \
  --expected-platform-version <approved-version> \
  --junit-output <report-dir>/core-tck.xml
```

Using `--config` rather than `--config-dir` is intentional: `--config-dir`
auto-discovers `instance.yaml` and would select test-owned mode. Existing-
instance mode checks the instance created by deploy and leaves it available for
shift-left. `module undeploy` owns final cleanup of that instance.

If no instance file is supplied to deploy, controller-only behavior is
preserved. In that case, `module test --instance <instance.yaml>` remains the
self-cleaning path for a temporary TCK-owned fixture.

## Failure and stop conditions

Stop and report instead of guessing when:

- the module GVK or singleton identity is unresolved;
- the generator finds multiple controller or init-container candidates;
- the expected related-image names differ between parent handler and rendered
  manifests;
- the nudge value is missing, empty, tag-based, or not pullable;
- the controller image token does not bind to the candidate operator image;
- the platform version is inferred rather than approved;
- the fixture identity differs from the generated definition;
- a shift-left test requires a fixture or service that has not been identified;
- cleanup ownership or finalizer behavior is unknown.

A successful offline lint is not evidence that the controller starts, the
handshake is consumed, the fixture becomes Ready, or the shift-left test can
run.

## Limitations

Platform Tools validation does not provide OpenShift controllers, external
object storage, OCI registries, credentials, product Routes, or module-specific
operand behavior. Runtime rehearsal is required for those behaviors. Static
image validation does not prove that a test image's entrypoint, environment,
external services, or test selection are correct.

## Maintenance

Keep this reference aligned with the released Platform Tools CLI. Re-check the
commands and file-discovery behavior whenever the runner image changes. Keep
module-specific resource names and test commands in the module's configuration
or examples, not in this generic reference.

## Further reading

- [ODH module handler registrations](https://github.com/opendatahub-io/opendatahub-operator/tree/main/internal/controller/modules)
- [Konflux image build results](https://konflux-ci.dev/docs/building/creating/#finding-the-built-images)
- [Konflux component nudges](https://konflux-ci.dev/docs/building/component-nudges/)
- [Module PipelineRun](shared-pipeline.md)
- [Konflux wiring](konflux-wiring.md)
