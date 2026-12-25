#!/usr/bin/env bash
# Runs every tests/test-*.sh; exits non-zero when one fails or none exists.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")"
shopt -s nullglob
tests=(test-*.sh)
[[ ${#tests[@]} -gt 0 ]] || { echo "No test files found" >&2; exit 1; }

failed=0
for test in "${tests[@]}"; do
  if bash "$test"; then
    echo "PASS $test"
  else
    echo "FAIL $test"
    failed=1
  fi
done
exit "$failed"
