#!/usr/bin/env bash
# A step of scripts/gate.sh as IntegrationTests.swift's StubbedGate runs it, by a symlink of the step's name. A file
# the test wrote itself would fail as "Text file busy" while a process another test forks still holds it open.
step=$(basename "$0")
[ "$step" = swift ] && step="swift $1"
echo "$step" >>"$STUBBED_GATE_CALLS"
if grep -qxF "$step" <<<"$STUBBED_GATE_FAILING"; then
  echo "error: $step says why"
  if [ "$step" = integration.sh ]; then
    echo "readme: ran and passed: all (1s)"
    echo "kotlin: FAILED: one test (1s)"
    echo "swift (Darwin): NOT RUN: no Mac"
  fi
  exit 1
fi
case $step in
  "swift test") echo "Test run with 1 test in 1 suite passed" ;;
  integration.sh) echo "kotlin: ran and passed: all (1s)" ;;
esac
