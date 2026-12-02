#!/usr/bin/env bash
# Engine SARIF post-processing controls: the fingerprint scheme in the
# engine template's jq is what keeps Code Scanning alerts distinct and
# stable across runs. Both regressions this harness guards against were
# template bugs no fixture control could see: same-rule diagnostics on
# one object shared a fingerprint (Code Scanning merges them into one
# alert; dismissing one dismisses both), and a scheme that disambiguated
# only multi-finding groups was unstable across the 1<->2 transition —
# the unchanged finding's fingerprint moved when a neighbor appeared.
#
# The harness extracts the jq program from the template itself — never a
# copy — and runs it on canned SARIF, so it needs no Go toolchain and no
# doubles. Failure-path behavior (exit codes, advisory downgrade, stream
# integrity) is covered by tests/integration.sh; this file owns the
# post-processing properties.
set -euo pipefail

skill="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
template="$skill/templates/lint-manifests.sh.tmpl"

failures=0
check() { # label command...
  local label="$1"; shift
  if "$@"; then printf 'PASS %s\n' "$label"
  else printf 'FAIL %s\n' "$label" >&2; failures=$((failures + 1)); fi
}

# Locate the SARIF post-processing jq in the engine template: the
# program between its invocation line and the closing quote of the
# redirect line.
start_line="$(grep -nF -- '--arg entry "$entry"' "$template" | cut -d: -f1)"
end_line="$(grep -nF -- "' \"\$report\" >" "$template" | cut -d: -f1)"
if [ -z "$start_line" ] || [ -z "$end_line" ] || [ "$end_line" -le "$start_line" ]; then
  printf 'cannot locate the SARIF post-processing jq in %s\n' "$template" >&2
  exit 2
fi
jqprog="$(sed -n "$((start_line + 1)),$((end_line - 1))p" "$template")"
if [ -z "$jqprog" ]; then
  printf 'extracted an empty jq program from %s\n' "$template" >&2
  exit 2
fi

result() { # rule kind namespace name message -> one SARIF result
  jq -cn --arg rule "$1" --arg kind "$2" --arg ns "$3" --arg name "$4" --arg msg "$5" '{
    ruleId: $rule,
    message: {text: $msg},
    locations: [{physicalLocation: {artifactLocation: {uri: "-"}, region: {startLine: 1}},
      logicalLocations: [{name: $name, kind: "Object Name"}, {name: $ns, kind: "Object Namespace"},
        {name: "v1", kind: "GVK/Version"}, {name: $kind, kind: "GVK/Kind"}]}]
  }'
}

corpus() { # out results... — canned SARIF report from result JSON
  local out="$1"; shift
  local results='' r
  for r in "$@"; do results="${results:+$results,}$r"; done
  jq -cn --argjson results "[${results:-}]" '{version: "2.1.0",
    runs: [{tool: {driver: {rules: [{id: "latest-tag"}, {id: "privileged-container"}]}},
      invocations: [{executionSuccessful: false}], results: $results}]}' > "$out"
}

post() { # in out — run the template's jq on a canned report
  jq --arg profile chart --arg entry charts/demo/Chart.yaml "$jqprog" "$1" > "$2"
}

fp_of() { # out message -> fingerprint of the result with that message
  jq -r --arg m "$2" '.runs[0].results[]
    | select(.message.text == $m) | .partialFingerprints.primaryLocationLineHash' "$1"
}

distinct_fingerprints() { # out expected-count
  [ "$(jq -r '[.runs[0].results[].partialFingerprints.primaryLocationLineHash] | unique | length' "$1")" = "$2" ]
}

non_empty_fingerprints() { # out
  jq -e 'all(.runs[0].results[];
      .partialFingerprints.primaryLocationLineHash | (type == "string" and length > 0))' "$1" >/dev/null
}

uris_rewritten() { # out — every location points at the profile entry file
  jq -e --arg entry charts/demo/Chart.yaml 'all(.runs[0].results[];
      all(.locations[]; .physicalLocation.artifactLocation.uri == $entry))' "$1" >/dev/null
}

category_labeled() { # out
  jq -e '.runs[0].automationDetails.id == "kube-linter/chart/"' "$1" >/dev/null
}

clean_report_empties() { # out
  jq -e '(.runs[0].results | length == 0)
    and .runs[0].automationDetails.id == "kube-linter/chart/"' "$1" >/dev/null
}

# The 1<->2 transition regression: a scheme that disambiguates only
# multi-finding groups moves the unchanged finding's fingerprint when a
# neighbor appears or disappears. The stable scheme keeps it identical.
transition_stable() { # alone in-group message
  local alone in_group
  alone="$(fp_of "$1" "$3")"
  in_group="$(fp_of "$2" "$3")"
  [ -n "$alone" ] && [ "$alone" = "$in_group" ]
}

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

# Same rule, same object, two diagnostics: kube-linter reports both with
# startLine 1 and identical object identity — only the message differs.
alpha="$(result privileged-container Deployment fixture two-privileged 'container "alpha" is privileged')"
beta="$(result privileged-container Deployment fixture two-privileged 'container "beta" is privileged')"
gamma="$(result privileged-container Deployment fixture other 'container "gamma" is privileged')"
delta="$(result latest-tag Pod other web 'image tag is mutable')"

corpus "$tmp/one.json" "$alpha"
corpus "$tmp/two.json" "$alpha" "$beta"
corpus "$tmp/many.json" "$alpha" "$beta" "$gamma" "$delta"
corpus "$tmp/none.json"

post "$tmp/one.json" "$tmp/one.sarif"
post "$tmp/two.json" "$tmp/two.sarif"
post "$tmp/many.json" "$tmp/many.sarif"
post "$tmp/none.json" "$tmp/none.sarif"

check 'same-rule diagnostics on one object keep distinct fingerprints' \
  distinct_fingerprints "$tmp/two.sarif" 2
check 'a finding keeps its fingerprint when a neighbor appears (1->2)' \
  transition_stable "$tmp/one.sarif" "$tmp/two.sarif" 'container "alpha" is privileged'
check 'a finding keeps its fingerprint when neighbors disappear (4->2)' \
  transition_stable "$tmp/many.sarif" "$tmp/two.sarif" 'container "alpha" is privileged'
check 'a multi-finding corpus yields unique fingerprints' \
  distinct_fingerprints "$tmp/many.sarif" 4
check 'every fingerprint is non-empty' non_empty_fingerprints "$tmp/many.sarif"
check 'results are attributed to the profile entry file' uris_rewritten "$tmp/many.sarif"
check 'the run is labeled with the profile category' category_labeled "$tmp/two.sarif"
check 'a clean report post-processes to an empty result set' \
  clean_report_empties "$tmp/none.sarif"

exit "$failures"
