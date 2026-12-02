#!/usr/bin/env bash
# Exercise the workflow template, the make entry points, and the
# single-profile lint engine with Go doubles.
set -uo pipefail

skill="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
root="$(mktemp -d "${TMPDIR:-/tmp}/kube-linter-tests.XXXXXX")" || exit 1
trap 'rm -rf -- "$root"' EXIT
mkdir -p "$root/bin"
passes=0
failures=0

check() {
  local label="$1"
  shift
  if "$@"; then
    passes=$((passes + 1))
    printf 'PASS %s\n' "$label"
  else
    failures=$((failures + 1))
    printf 'FAIL %s\n' "$label"
  fi
}

cat > "$root/bin/go" <<'GO'
#!/usr/bin/env bash
set -uo pipefail
[ . -ef "$TEST_CONSUMER" ] && [ -z "$GOFLAGS" ] && [ "$GOWORK" = off ] && [ "$GOTOOLCHAIN" = auto ] || exit 97
case "$2" in
  helm.sh/helm/v4/cmd/helm@v4.3.2)
    [ "$*" = 'run helm.sh/helm/v4/cmd/helm@v4.3.2 template demo charts/demo --namespace test --include-crds -f values production.yaml' ] || exit 98
    printf 'render\n' >> "$TEST_CALLS"
    case "$TEST_SCENARIO" in
      render-error|chart-render-error) printf 'renderer diagnostic\n' >&2; exit 2 ;;
      empty-render) printf -- '---\n# empty\n'; exit 0 ;;
      comment-only-doc)
        # What helm emits when a template's static comments survive a
        # false conditional: a comment-only (null) document.
        printf -- '---\n# Source: demo/templates/optional.yaml\n# optional component, disabled by values\n---\napiVersion: v1\nkind: Pod\nmetadata:\n  name: test\n'
        exit 0
        ;;
      linter-early-exit)
        # Simulate go run reporting a child killed by SIGPIPE, then fill
        # the pipe beyond its buffer so the early-exiting linter kills us.
        printf 'signal: broken pipe\n' >&2
        awk 'BEGIN { for (i = 0; i < 100000; i++) print "apiVersion: v1" }'
        exit $?
        ;;
    esac
    printf 'apiVersion: v1\nkind: Pod\nmetadata:\n  name: test\n'
    ;;
  sigs.k8s.io/kustomize/kustomize/v5@v5.8.1)
    [ "$*" = 'run sigs.k8s.io/kustomize/kustomize/v5@v5.8.1 build --enable-helm overlays/prod' ] || exit 98
    printf 'render\n' >> "$TEST_CALLS"
    case "$TEST_SCENARIO" in
      render-error) printf 'renderer diagnostic\n' >&2; exit 2 ;;
      empty-render) printf -- '---\n# empty\n'; exit 0 ;;
      comment-only-doc)
        printf -- '---\n# Source: demo/templates/optional.yaml\n# optional component, disabled by values\n---\napiVersion: v1\nkind: Pod\nmetadata:\n  name: test\n'
        exit 0
        ;;
      linter-early-exit)
        printf 'signal: broken pipe\n' >&2
        awk 'BEGIN { for (i = 0; i < 100000; i++) print "apiVersion: v1" }'
        exit $?
        ;;
    esac
    printf 'apiVersion: v1\nkind: Pod\nmetadata:\n  name: test\n'
    ;;
  github.com/mikefarah/yq/v4@v4.54.3)
    [ "$*" = 'run github.com/mikefarah/yq/v4@v4.54.3 eval --header-preprocess=false select(. != null) -' ] || exit 98
    printf 'filter\n' >> "$TEST_CALLS"
    # Drop documents whose lines are all comments or blanks — the null
    # documents the real filter drops with --header-preprocess=false;
    # yq's default slurps a leading comment-only document into the
    # first document's header, so the double must model the flag's
    # semantics, leading document included. Re-emit the rest with
    # separators between kept documents only. exec, so a SIGPIPE death
    # while the early-exited linter's pipe is gone propagates as 141.
    exec awk '
      BEGIN { first = 1 }
      function flush() {
        if (content) {
          if (!first) printf "---\n"
          printf "%s", doc
          first = 0
        }
        doc = ""; content = 0
      }
      /^---[[:space:]]*$/ { flush(); next }
      {
        doc = doc $0 "\n"
        if ($0 !~ /^[[:space:]]*#/ && $0 !~ /^[[:space:]]*$/) content = 1
      }
      END { flush() }
    '
    ;;
  golang.stackrox.io/kube-linter/cmd/kube-linter@v0.8.3)
    printf 'lint\n' >> "$TEST_CALLS"
    shift 2
    if [ "$TEST_SCENARIO" = linter-early-exit ]; then
      printf 'Error: failed to load config: reading file: Config File "nonexistent" Not Found\n' >&2
      exit 1
    fi
    text='' sarif='' stdin=''
    while [ "$#" -gt 0 ]; do
      case "$1" in
        lint) shift ;;
        --config) [ -f "$2" ] || exit 99; shift 2 ;;
        --fail-if-no-objects-found|--fail-on-invalid-resource) shift ;;
        --format)
          [ "$3" = --output ] || exit 99
          case "$2" in plain) text="$4" ;; sarif) sarif="$4" ;; *) exit 99 ;; esac
          shift 4
          ;;
        -) stdin=1; shift ;;
        *) exit 99 ;;
      esac
    done
    [ -n "$text" ] && [ -n "$sarif" ] && [ -n "$stdin" ] || exit 99
    # Lint from stdin like the real tool, and record stream integrity.
    IFS= read -r first || first=''
    cat > /dev/null
    if [ "$first" != 'apiVersion: v1' ]; then
      printf 'Error: no valid objects found\nexit status 1\n' >&2
      exit 1
    fi
    printf 'stdin-ok\n' >> "$TEST_CALLS"
    case "$TEST_SCENARIO" in
      missing) exit 0 ;;
      malformed) printf 'KubeLinter\n' > "$text"; printf 'invalid SARIF\n' > "$sarif"; exit 0 ;;
      zero-checks)
        printf 'KubeLinter\n' > "$text"
        printf '{"version":"2.1.0","runs":[{"tool":{"driver":{"rules":[]}},"invocations":[{"executionSuccessful":true}],"results":[]}]}\n' > "$sarif"
        exit 0
        ;;
      clean|chart-render-error|comment-only-doc)
        printf 'KubeLinter\nNo lint errors found\n' > "$text"
        printf '{"version":"2.1.0","runs":[{"tool":{"driver":{"name":"kube-linter","rules":[{"id":"latest-tag"}]}},"invocations":[{"executionSuccessful":true}],"results":[]}]}\n' > "$sarif"
        exit 0
        ;;
    esac
    check=latest-tag
    message='native diagnostic: image is mutable'
    status=1
    case "$TEST_SCENARIO" in
      cel-error) message='error evaluating CEL check expression: unavailable';;
      schema-error) message='error while processing resource: schema unavailable';;
      invalid-load) check=failed-to-load-object ;;
      wrong-exit) status=2 ;;
      wrong-stderr) printf 'unexpected tool failure\n' >&2 ;;
      contradiction) status=0 ;;
      log-format) message=$'first\n::error::embedded ##[error] syntax' ;;
      toolchain-switch)
        # What GOTOOLCHAIN=auto prints when the pinned module needs a
        # newer toolchain (cmd/go/internal/toolchain/switch.go).
        printf 'go: golang.stackrox.io/kube-linter/cmd/kube-linter@v0.8.3 requires go >= 1.25.5; switching to go1.26.11\n' >&2 ;;
    esac
    if [ "$TEST_SCENARIO" != missing-text ]; then printf '%s\n' "$message" > "$text"; fi
    jq -n --arg check "$check" --arg message "$message" '{
      version:"2.1.0",
      runs:[{tool:{driver:{name:"kube-linter",rules:[{id:"latest-tag"}]}},
             invocations:[{executionSuccessful:false}],
             results:[{ruleId:$check,message:{text:$message},locations:[{physicalLocation:
               {artifactLocation:{uri:"-"},region:{startLine:1}},
               logicalLocations:[{name:"test",kind:"Object Name"},{name:"",kind:"Object Namespace"},
                 {name:"",kind:"GVK/Group"},{name:"v1",kind:"GVK/Version"},{name:"Pod",kind:"GVK/Kind"}]}]}]}]
    }' > "$sarif"
    # Same check, same object, two results: only the message distinguishes
    # them, so the SARIF fingerprints must too.
    if [ "$TEST_SCENARIO" = two-findings ]; then
      message2='native diagnostic: second image is mutable'
      printf '%s\n' "$message2" >> "$text"
      jq --arg check "$check" --arg message "$message2" '
        .runs[0].results += [{ruleId:$check,message:{text:$message},
          locations:.runs[0].results[0].locations}]
      ' "$sarif" > "$sarif.new" && mv "$sarif.new" "$sarif"
      printf 'Error: found 2 lint errors\nexit status 1\n' >&2
      exit "$status"
    fi
    if [ "$TEST_SCENARIO" = finding ] || [ "$TEST_SCENARIO" = toolchain-switch ]; then printf 'Error: found 1 lint errors\nexit status 1\n' >&2; fi
    exit "$status"
    ;;
  *) exit 99 ;;
esac
GO
chmod +x "$root/bin/go"

specialize_engine() {
  local consumer="$1"
  mkdir -p "$consumer/hack"
  printf 'checks: {}\n' > "$consumer/.kube-linter.yaml"
  # The profile entries must be committed files: SARIF findings are
  # attributed to them.
  mkdir -p "$consumer/charts/demo" "$consumer/overlays/prod"
  printf '# chart\n' > "$consumer/charts/demo/Chart.yaml"
  printf '# overlay\n' > "$consumer/overlays/prod/kustomization.yaml"
  sed -e 's|__PLACEHOLDER_CONFIG_PATH__|.kube-linter.yaml|g' \
      -e 's|__PLACEHOLDER_KUBE_LINTER_PIN__|v0.8.3|g' \
      "$skill/templates/lint-manifests.sh.tmpl" > "$consumer/hack/lint-manifests.sh"
}

specialize_registry() {
  local consumer="$1" advisory="$2"
  # A slash-separated profile name (overlays/prod) exercises the registry,
  # the engine validation, and the flattened SARIF file name.
  sed -e 's|__PLACEHOLDER_PROFILE_LIST__|chart overlays/prod|' \
      -e '/^__PLACEHOLDER_PROFILE_TARGETS__$/d' \
      "$skill/templates/lint-manifests.mk.tmpl" > "$consumer/hack/lint-manifests.mk"
  if [ "$advisory" = yes ]; then
    printf '\n# Test override: advisory chart profile; re-arm by deleting the line.\nlint-manifests/chart: export KUBE_LINTER_FAIL_ON_FINDINGS = false\n' \
      >> "$consumer/hack/lint-manifests.mk"
  fi
  cat >> "$consumer/hack/lint-manifests.mk" <<'MK'

lint-manifests/chart:
	bash ./hack/lint-manifests.sh chart charts/demo/Chart.yaml \
	  helm.sh/helm/v4/cmd/helm@v4.3.2 template demo charts/demo --namespace test --include-crds -f 'values production.yaml'

lint-manifests/overlays/prod:
	bash ./hack/lint-manifests.sh overlays/prod overlays/prod/kustomization.yaml \
	  sigs.k8s.io/kustomize/kustomize/v5@v5.8.1 build --enable-helm overlays/prod
MK
  printf 'include hack/lint-manifests.mk\n' > "$consumer/Makefile"
}

check_workflow() {
  local workflow="$root/workflow.yml"
  sed -e 's|__PLACEHOLDER_DEFAULT_BRANCH__|main|g' \
    -e 's|__PLACEHOLDER_GO_VERSION__|1.27.3|g' \
    "$skill/templates/github-actions.yml.tmpl" > "$workflow"
  GOFLAGS='' GOWORK=off go run github.com/mikefarah/yq/v4@v4.54.3 eval -o=json '.' "$workflow" > "$workflow.json" || return 1
  jq -e '
    .permissions == {"contents":"read"}
    and (.on | has("pull_request") and has("workflow_dispatch") and .push.branches == ["main"])
    and (.jobs.profiles |
      .["runs-on"] == "ubuntu-latest"
      and .permissions == {"contents":"read"}
      and .outputs.matrix == "${{ steps.profiles.outputs.matrix }}"
      and (.steps | length == 2
        and .[0].uses == "actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1"
        and .[0].with."persist-credentials" == false
        and .[1].name == "Discover lint profiles"
        and .[1].id == "profiles"
        and (.[1].run | contains("make -s print-lint-profiles")
                         and contains("exit 1")
                         and contains("{profile: .}"))))
    and (.jobs."kube-linter" |
      .needs == "profiles"
      and .name == "kube-linter (${{ matrix.profile }})"
      and .strategy."fail-fast" == false
      and .strategy.matrix == "${{ fromJSON(needs.profiles.outputs.matrix) }}"
      and .env."KUBE_LINTER_FAIL_ON_FINDINGS" == "true"
      and .permissions == {"contents":"read","security-events":"write"}
      and (.steps | length == 5
        and .[0].uses == "actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1"
        and .[0].with."persist-credentials" == false
        and .[1].uses == "actions/setup-go@d8cbb8045d7f43706b9177cceb36c1f91a6644d5"
        and .[1].if == "hashFiles(\u0027go.mod\u0027) != \u0027\u0027"
        and .[1].with."go-version-file" == "go.mod"
        and .[2].uses == "actions/setup-go@d8cbb8045d7f43706b9177cceb36c1f91a6644d5"
        and .[2].if == "hashFiles(\u0027go.mod\u0027) == \u0027\u0027"
        and .[2].with."go-version" == "1.27.3"
        and .[3].name == "Lint manifests"
        and .[3].id == "lint"
        and .[3].env == {"KUBE_LINTER_SARIF_DIR":"${{ runner.temp }}/kube-linter",
                         "LINT_PROFILE":"${{ matrix.profile }}"}
        and (.[3].run | contains("^[a-z0-9][a-z0-9_-]*(/[a-z0-9][a-z0-9_-]*)*$")
                         and contains("make \"lint-manifests/$LINT_PROFILE\"")
                         and (contains("${{ matrix.profile }}") | not))
        and .[4].uses == "github/codeql-action/upload-sarif@915412ff23e8b7659517e607487dbeae018f2934"
        and .[4].if == "${{ !cancelled() && steps.lint.outputs.sarif-ready == \u0027true\u0027 && (github.event_name != \u0027pull_request\u0027 || !github.event.pull_request.head.repo.fork) }}"
        and .[4].with.sarif_file == "${{ runner.temp }}/kube-linter"))
  ' "$workflow.json" >/dev/null || return 1
}

run_case() {
  local variant="$1" scenario="$2" mode="$3" expected="$4" target="${5:-chart}"
  local dir="$root/$variant-$scenario-$mode-$target"
  local consumer="$dir/consumer" status profiles_run=1 log="$dir/log" profile entry
  mkdir -p "$dir/scratch"
  specialize_engine "$consumer"
  case "$variant" in
    direct) ;;
    advisory) specialize_registry "$consumer" yes ;;
    *) specialize_registry "$consumer" no ;;
  esac
  if [ "$variant" = aggregate ]; then profiles_run=2; fi
  printf 'prior step summary\n' > "$dir/summary"
  : > "$dir/calls"
  : > "$dir/outputs"
  (
    export PATH="$root/bin:$PATH" TMPDIR="$dir/scratch" GITHUB_ACTIONS=true GITHUB_STEP_SUMMARY="$dir/summary"
    export TEST_CONSUMER="$consumer" TEST_SCENARIO="$scenario" TEST_CALLS="$dir/calls"
    if [ "$mode" = unset ]; then unset KUBE_LINTER_FAIL_ON_FINDINGS
    else export KUBE_LINTER_FAIL_ON_FINDINGS="$mode"
    fi
    if [ "$variant" = direct ]; then
      unset KUBE_LINTER_SARIF_DIR GITHUB_OUTPUT
      if [ "$target" = chart ]; then
        /bin/bash "$consumer/hack/lint-manifests.sh" chart charts/demo/Chart.yaml \
          helm.sh/helm/v4/cmd/helm@v4.3.2 template demo charts/demo \
          --namespace test --include-crds -f 'values production.yaml'
      else
        /bin/bash "$consumer/hack/lint-manifests.sh" overlays/prod overlays/prod/kustomization.yaml \
          sigs.k8s.io/kustomize/kustomize/v5@v5.8.1 build --enable-helm overlays/prod
      fi
    else
      export KUBE_LINTER_SARIF_DIR="$dir/sarif" GITHUB_OUTPUT="$dir/outputs"
      if [ "$variant" = aggregate ]; then
        make -C "$consumer" lint-manifests
      else
        make -C "$consumer" "lint-manifests/$target"
      fi
    fi
  ) > "$log" 2>&1
  status=$?
  if [ "$expected" = 0 ]; then [ "$status" -eq 0 ] || { cat "$log"; return 1; }
  else [ "$status" -ne 0 ] && [ "$status" -lt 3 ] || { cat "$log"; return 1; }
  fi
  [ "$(cat "$dir/summary")" = 'prior step summary' ] && [ -z "$(ls -A "$dir/scratch")" ] || return 1
  if grep -Eq '^[[:space:]]*::|##\[' "$log"; then return 1; fi
  if [ "$mode" = invalid ] || [ -z "$mode" ]; then
    [ ! -s "$dir/calls" ] && grep -qF 'must be' "$log"
    return
  fi
  local renders="$profiles_run" filters="$profiles_run" lints="$profiles_run" stdins="$profiles_run"
  case "$scenario" in
    render-error|empty-render|linter-early-exit) stdins=0 ;;
    chart-render-error) if [ "$variant" = aggregate ]; then stdins=1; else stdins=0; fi ;;
  esac
  [ "$(grep -cx render "$dir/calls")" -eq "$renders" ] &&
    [ "$(grep -cx filter "$dir/calls")" -eq "$filters" ] &&
    [ "$(grep -cx lint "$dir/calls")" -eq "$lints" ] &&
    [ "$(grep -cx stdin-ok "$dir/calls")" -eq "$stdins" ] || return 1
  case "$variant:$scenario" in
    profile:clean|profile:finding|profile:two-findings|profile:comment-only-doc|aggregate:clean|aggregate:finding|advisory:finding)
      grep -qxF 'sarif-ready=true' "$dir/outputs" || return 1
      for profile in chart overlays/prod; do
        [ "$variant" != aggregate ] && [ "$profile" != chart ] && continue
        entry="$([ "$profile" = chart ] && printf 'charts/demo/Chart.yaml' || printf 'overlays/prod/kustomization.yaml')"
        sarif="$dir/sarif/${profile//\//-}.sarif"
        jq -e --arg profile "$profile" --arg entry "$entry" '
          .version == "2.1.0" and (.runs | length == 1)
          and .runs[0].automationDetails.id == ("kube-linter/" + $profile + "/")
          and all(.runs[0].results[];
              (.partialFingerprints.primaryLocationLineHash ==
                (.ruleId + ":Pod//test:" + ((.message.text // "") | gsub("\\s+"; " "))))
              and all(.locations[];
                  .physicalLocation.artifactLocation.uri == $entry
                  and .physicalLocation.region.startLine == 1))
        ' "$sarif" >/dev/null || return 1
        if [ "$scenario" = two-findings ]; then
          jq -e '.runs[0].results | length == 2
            and (map(.partialFingerprints.primaryLocationLineHash) | unique | length == 2)' \
            "$sarif" >/dev/null || return 1
        fi
      done
      ;;
    aggregate:chart-render-error)
      grep -qxF 'sarif-ready=true' "$dir/outputs" &&
        [ -f "$dir/sarif/overlays-prod.sarif" ] && [ ! -e "$dir/sarif/chart.sarif" ] || return 1
      ;;
    *)
      [ ! -s "$dir/outputs" ] && { [ ! -d "$dir/sarif" ] || [ -z "$(ls -A "$dir/sarif" 2>/dev/null)" ]; } || return 1
      ;;
  esac
  case "$scenario:$mode" in
    clean:*|comment-only-doc:*) grep -qF 'clean (' "$log" ;;
    finding:*|two-findings:*)
      if [ "$variant" = advisory ] || [ "$mode" = false ]; then grep -qF 'WARNING [' "$log"
      else grep -qF 'ERROR [' "$log"; fi
      grep -qF 'native diagnostic: image is mutable' "$log"
      if [ "$scenario" = two-findings ]; then
        grep -qF 'native diagnostic: second image is mutable' "$log"
      fi
      ;;
    render-error:*|chart-render-error:*)
      # The failure summary is public; the raw renderer stderr is not.
      grep -qF 'render failed' "$log" &&
        grep -qF 'renderer diagnostics suppressed (1 line(s); may contain values)' "$log" &&
        ! grep -qxF 'renderer diagnostic' "$log" ;;
    empty-render:*) grep -qF 'render produced no objects' "$log" ;;
    linter-early-exit:*)
      grep -qF 'missing or invalid lint report' "$log" &&
        ! grep -qF 'render failed' "$log" &&
        grep -qF 'Error: failed to load config' "$log"
      ;;
    log-format:*) grep -qF 'kube-linter:   ::error::embedded # #[error] syntax' "$log" ;;
    toolchain-switch:*)
      # The go toolchain-switch notice is informational: findings stay
      # findings, not an unclassifiable failure.
      grep -qF 'finding(s)' "$log" &&
        ! grep -qF 'lint could not complete' "$log" &&
        ! grep -qF 'switching to' "$log" ;;
    *) grep -qF 'ERROR [' "$log" ;;
  esac
  if [ "$variant:$scenario" = aggregate:chart-render-error ]; then
    grep -qF '[overlays/prod] clean' "$log"
  fi
}

check_unknown_profile() {
  local dir="$root/unknown"
  local consumer="$dir/consumer" status
  mkdir -p "$dir/scratch"
  specialize_engine "$consumer"
  specialize_registry "$consumer" no
  : > "$dir/calls"
  (
    export PATH="$root/bin:$PATH" TMPDIR="$dir/scratch"
    export TEST_CONSUMER="$consumer" TEST_SCENARIO=clean TEST_CALLS="$dir/calls"
    make -C "$consumer" lint-manifests/typo
  ) > "$dir/log" 2>&1
  status=$?
  [ "$status" -ne 0 ] && [ "$status" -lt 3 ] && grep -qF 'No rule to make target' "$dir/log" &&
    [ ! -s "$dir/calls" ]
}

check_print_profiles() {
  local dir="$root/print"
  local consumer="$dir/consumer"
  specialize_engine "$consumer"
  specialize_registry "$consumer" no
  [ "$(make -C "$consumer" -s print-lint-profiles)" = $'chart\noverlays/prod' ]
}

check_matrix_conversion() {
  # The workflow's discovery pipeline, end to end from a real registry:
  # print-lint-profiles output converted to the matrix object CI
  # consumes via fromJSON.
  local dir="$root/matrix"
  local consumer="$dir/consumer" profiles matrix
  specialize_engine "$consumer"
  specialize_registry "$consumer" no
  profiles="$(make -C "$consumer" -s print-lint-profiles)" || return 1
  matrix="$(printf '%s\n' "$profiles" \
    | jq -Rsc 'split("\n") | map(select(length > 0)) | {profile: .}')" || return 1
  jq -e '.profile == ["chart","overlays/prod"]' >/dev/null <<<"$matrix"
}

check 'workflow template' check_workflow
for target in chart overlays/prod; do
  check "direct $target clean" run_case direct clean true 0 "$target"
  check "direct $target strict findings" run_case direct finding true 1 "$target"
  check "direct $target advisory findings" run_case direct finding false 0 "$target"
  check "direct $target operational error" run_case direct cel-error true 1 "$target"
done
check 'default policy is strict' run_case direct finding unset 1
check 'invalid policy fails before rendering' run_case direct clean invalid 1
check 'empty policy fails before rendering' run_case direct clean '' 1
check 'renderer failure fails the profile' run_case direct render-error false 1
check 'empty render fails the profile' run_case direct empty-render false 1
check 'comment-only documents are filtered before linting' run_case direct comment-only-doc true 0
check 'comment-only documents filtered through the make target' run_case profile comment-only-doc true 0
check 'linter early exit reports the root cause' run_case direct linter-early-exit false 1
check 'diagnostics remain plain text' run_case direct log-format false 0
check 'go toolchain switch stays a known diagnostic' run_case direct toolchain-switch true 1
for scenario in cel-error schema-error invalid-load missing missing-text malformed zero-checks wrong-exit wrong-stderr contradiction; do
  check "$scenario fails in advisory mode" run_case direct "$scenario" false 1
done
check 'make profile target clean' run_case profile clean true 0
check 'make profile target strict findings' run_case profile finding true 1
check 'make profile target advisory findings' run_case profile finding false 0
check 'make profile target operational error' run_case profile cel-error true 1
check 'same-rule findings on one object keep distinct fingerprints' run_case profile two-findings true 1
check 'make aggregate clean' run_case aggregate clean true 0
check 'make aggregate strict findings' run_case aggregate finding true 1
check 'make aggregate advisory findings' run_case aggregate finding false 0
check 'make aggregate runs all profiles after a render failure' run_case aggregate chart-render-error true 1
check 'make target-specific advisory override' run_case advisory finding true 0
check 'make advisory override without an environment policy' run_case advisory finding unset 0
check 'make unknown profile fails closed' check_unknown_profile
check 'make print-lint-profiles' check_print_profiles
check 'workflow matrix discovery conversion' check_matrix_conversion

printf '%s passed, %s failed\n' "$passes" "$failures"
[ "$failures" -eq 0 ]
