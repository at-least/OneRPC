#!/usr/bin/env bash
set -euo pipefail
[ $# -eq 1 ] || { echo "usage: scripts/gate.sh <ssh host of a Mac that runs Swift>" >&2; exit 2; }
[ "$(uname)" = Linux ] || { echo "scripts/gate.sh runs from Linux and tests on the Mac over ssh; this is $(uname)" >&2; exit 2; }
mac=$1
cd "$(dirname "$0")/.."
. scripts/failing-lines.sh
PATH=$HOME/.local/share/swiftly/bin:$PATH

run() {
  local step=$1 output began=$SECONDS
  shift
  if output=$("$@" 2>&1); then
    echo "$step: ok ($((SECONDS - began))s)"
  else
    printf '%s\n' "$output"
    echo "$step: FAILED ($((SECONDS - began))s)"
    return 1
  fi
}

# what a writer mends in seconds, and what the test steps need, ends the gate
check() {
  run "$@" && return
  case $1 in
    format) echo "gate: failed at format: run scripts/swift-format.sh format" ;;
    *) echo "gate: failed at $1" ;;
  esac
  exit 1
}

reached() {
  ssh -o BatchMode=yes -o ConnectTimeout=5 "$mac" true && return
  echo "gate: the Mac \"$mac\" is not reached by ssh: check that it is on, that \"$mac\" is its ssh host name, and that its key needs no passphrase typed (ssh -o BatchMode=yes $mac true)"
  exit 1
}

# swift test exits 0 when no test ran.
tests() {
  local output lines status=0
  output=$(env -u ONERPC_UPDATE swift test --skip-build 2>&1) || status=$?
  lines=$(grep -E "$failing_lines" <<<"$output" | head -60)
  if [ -n "$lines" ]; then printf '%s\n' "$lines"; else tail -n 20 <<<"$output"; fi
  [ "$status" -eq 0 ] || return "$status"
  if grep -q 'Test run with 0 tests' <<<"$output"; then
    echo "a test target ran no test"
    return 1
  fi
  grep -Eq 'Test run with [1-9][0-9]* tests? in .* passed' <<<"$output" || { echo "no test ran"; return 1; }
}

acceptance() {
  if grep -rn '@testable' Tests/AcceptanceTests; then
    echo "Tests/AcceptanceTests imports with @testable: a test that needs what is not public is a unit test, in Tests/OneRPCTests"
    return 1
  fi
}

reached
check format scripts/swift-format.sh lint
check acceptance acceptance
check build swift build --build-tests
check kotlin-lint scripts/kotlin-lint.sh lint

# each test step runs to its end, so one run shows every failure
failed=()
run test tests || failed+=(test)
# its steps are printed as each ends
began=$SECONDS
apps=$(mktemp)
trap 'rm -f "$apps"' EXIT
if ./integration.sh "$mac" 2>&1 | sed -u 's/^/  /' | tee "$apps"; then
  echo "apps: ok ($((SECONDS - began))s)"
else
  echo "apps: FAILED ($((SECONDS - began))s)"
  while IFS= read -r step; do
    failed+=("apps' $step")
  done < <(sed -nE 's/^  ([^:]+): (FAILED|NOT RUN): .*/\1/p' "$apps")
  [[ ${failed[*]} == *"apps' "* ]] || failed+=(apps)
fi
if [ ${#failed[@]} -gt 0 ]; then
  names=$(printf ', %s' "${failed[@]}")
  echo "gate: failed at ${names:2}"
  exit 1
fi
echo "gate: ok"
