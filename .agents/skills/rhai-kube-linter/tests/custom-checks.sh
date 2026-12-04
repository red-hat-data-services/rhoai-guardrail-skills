#!/usr/bin/env bash
# Fixture controls for the custom CEL checks: a positive control that must
# fire and negative controls that must stay silent, run through the pinned
# kube-linter.
#
# Usage: tests/custom-checks.sh [config]
#
# Defaults to the skill's template. Pass a config adapted from it (for
# example a repository's .kube-linter.yaml) to verify the adaptation:
# hand-copying CEL expressions is where subtle typos slip in unnoticed —
# one adaptation compared a RoleBinding's namespace with itself, which
# silenced the cross-namespace control.
#
# A control asserts more than the finding count. A positive control that
# stays silent is a control failure, not evidence the check does not
# fire: it must exit non-zero with the expected check name and count.
# And "no valid objects found" voids the control outright — a fixture
# label like `app: y` parses as a YAML 1.1 boolean, the object is
# silently dropped at decode, and the check appears not to fire. The
# scalar scan below rejects that fixture class.
#
# Requires go; downloads the pinned kube-linter on first use.
set -euo pipefail

skill="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
config="${1:-$skill/templates/kube-linter.yaml}"
version="v0.8.3"

[ -f "$config" ] || { printf 'config not found: %s\n' "$config" >&2; exit 2; }

out='' status=0
run() { # fixture: lint it; combined output in $out, exit status in $status
  out="$(env GOFLAGS= GOWORK=off GOTOOLCHAIN=auto go run "golang.stackrox.io/kube-linter/cmd/kube-linter@$version" lint \
    --config "$config" --format plain "$1" 2>&1)" && status=0 || status=$?
}

failures=0
boolean_like_scalars='(y|Y|n|N|yes|Yes|YES|no|No|NO|on|On|ON|off|Off|OFF)'
assert() { # label expected-count fixture [check-name]
  local label="$1" expected="$2" fixture="$3" check="${4:-sa-subject-exists}" count
  if grep -Eq ":[[:space:]]*${boolean_like_scalars}([[:space:]]+#.*)?\$" "$fixture"; then
    printf 'FAIL %s: fixture has an unquoted YAML 1.1 boolean-like scalar (y/n/yes/no/on/off); quote it or pick another value — the object is silently dropped at decode and the control is void\n' "$label" >&2
    failures=$((failures + 1))
    return
  fi
  run "$fixture"
  if grep -qF 'no valid objects found' <<<"$out"; then
    printf 'FAIL %s: no valid objects found — the fixture decoded to nothing; fix the fixture, the control is void\n' "$label" >&2
    failures=$((failures + 1))
    return
  fi
  count="$(grep -c "check: $check" <<<"$out" || true)"
  if [ "$status" -gt 1 ]; then
    printf 'FAIL %s: kube-linter exited %s (operational failure)\n' "$label" "$status" >&2
    failures=$((failures + 1))
  elif [ "$expected" -gt 0 ]; then
    # Positive control: the linter must exit 1 (findings) with the
    # expected check name and count.
    if [ "$status" -ne 1 ]; then
      printf 'FAIL %s: positive control exited %s, expected 1 — silence on a positive control is a control failure, not evidence\n' "$label" "$status" >&2
      failures=$((failures + 1))
    elif [ "$count" -eq "$expected" ]; then
      printf 'PASS %s: %s finding(s)\n' "$label" "$count"
    else
      printf 'FAIL %s: %s finding(s), expected %s\n' "$label" "$count" "$expected" >&2
      failures=$((failures + 1))
    fi
  elif [ "$status" -eq 0 ] && [ "$count" -eq 0 ]; then
    printf 'PASS %s: silent\n' "$label"
  else
    printf 'FAIL %s: negative control exited %s with %s finding(s)\n' "$label" "$status" "$count" >&2
    failures=$((failures + 1))
  fi
}

assert 'cross-namespace subject fires' 1 "$skill/tests/fixtures/sa-subject-exists-positive.yaml"
assert 'same-namespace and explicit-namespace subjects stay silent' 0 "$skill/tests/fixtures/sa-subject-exists-negative.yaml"

# RBAC tightness controls. The positive fixture reproduces the real
# data-connect-hub manager-role shape (secrets mixed into a broad verb
# set with update next to patch, plus a separate unscoped RBAC-write
# rule and a namespaced-only ClusterRole); the negative fixture is the
# post-fix shape (dedicated secrets rule, patch without update,
# resourceNames-scoped RBAC write, cluster-scoped namespace watch
# justifying the ClusterRole); the edge fixture covers the shapes that
# must stay silent without CEL evaluation errors: aggregate ClusterRoles
# (rules serialize as null), a custom resource named "roles" in a
# foreign API group, and create under resourceNames (a dead grant: the
# authorizer matches resourceNames only against the requested object's
# name, which a create request does not carry).
assert 'secrets mixed with other resources fires' 1 "$skill/tests/fixtures/rbac-tightness-positive.yaml" rbac-secrets-mixed-resources
assert 'dedicated secrets rule stays silent' 0 "$skill/tests/fixtures/rbac-tightness-negative.yaml" rbac-secrets-mixed-resources
assert 'aggregate roles and dead grants stay silent' 0 "$skill/tests/fixtures/rbac-tightness-edge.yaml" rbac-secrets-mixed-resources
assert 'update next to patch fires' 1 "$skill/tests/fixtures/rbac-tightness-positive.yaml" rbac-redundant-update-verb
assert 'patch without update stays silent' 0 "$skill/tests/fixtures/rbac-tightness-negative.yaml" rbac-redundant-update-verb
assert 'aggregate roles and dead grants stay silent' 0 "$skill/tests/fixtures/rbac-tightness-edge.yaml" rbac-redundant-update-verb
assert 'namespaced-only ClusterRole fires' 1 "$skill/tests/fixtures/rbac-tightness-positive.yaml" rbac-clusterrole-namespaced-only
assert 'ClusterRole with a cluster-scoped rule stays silent' 0 "$skill/tests/fixtures/rbac-tightness-negative.yaml" rbac-clusterrole-namespaced-only
assert 'aggregate roles and dead grants stay silent' 0 "$skill/tests/fixtures/rbac-tightness-edge.yaml" rbac-clusterrole-namespaced-only
assert 'unscoped write on RBAC objects fires' 1 "$skill/tests/fixtures/rbac-tightness-positive.yaml" rbac-write-rbac-escalation
assert 'resourceNames-scoped write and read-only RBAC access stay silent' 0 "$skill/tests/fixtures/rbac-tightness-negative.yaml" rbac-write-rbac-escalation
assert 'foreign-group roles and resourceNames-scoped create stay silent' 0 "$skill/tests/fixtures/rbac-tightness-edge.yaml" rbac-write-rbac-escalation

exit "$failures"
