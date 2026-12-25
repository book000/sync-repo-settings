#!/usr/bin/env bash
# The multi-block config format.
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

for owner in alpha beta gamma Beta; do
  stub_owner "$owner" "[{\"name\":\"repo\",\"full_name\":\"${owner,,}/repo\"}]"
  fixture "GET repos/$owner/repo/actions/permissions/workflow" '{"default_workflow_permissions":"read","can_approve_pull_request_reviews":false}'
done

expect_fail() { [[ $RC != 0 ]] || fail "expected a failure"; }
expect_no_calls() { assert_eq "" "$(cat "$T/calls")"; }
section() { awk -v p="Processing: $1" '$0 == p {f=1; next} /^Processing: /{f=0} f' "$T/err"; }

# alpha: workflow permissions "write"; beta: only the approval flag differs from the stubbed state.
cat > "$T/two.json" <<'JSON'
[
  {"targets": ["alpha"],
   "defaults": {"workflow_permissions": {"mode": "upsert", "values": {"default_workflow_permissions": "write", "can_approve_pull_request_reviews": false}}},
   "rules": []},
  {"targets": ["beta"],
   "defaults": {"workflow_permissions": {"mode": "upsert", "values": {"default_workflow_permissions": "read", "can_approve_pull_request_reviews": true}},
                "actions_variables": {"mode": "skip"}},
   "rules": []}
]
JSON
run_script --dry-run --verbose "$T/two.json"
assert_ok
[[ "$(section alpha/repo)" == *'default: read → write'* ]]
[[ "$(section alpha/repo)" == *'actions_variables: not configured, skipped'* ]]
[[ "$(section alpha/repo)" != *'can_approve'* ]]
[[ "$(section beta/repo)" == *'can_approve: false → true'* ]]
[[ "$(section beta/repo)" != *'default:'* ]]
[[ "$(section beta/repo)" == *'actions_variables: skipped'* ]]
grep -q 'Targets: alpha beta' "$T/err"
printf '%s\n' 'PASS: each owner gets only its own block'

cat > "$T/one.json" <<'JSON'
{"targets": ["alpha"], "defaults": {"workflow_permissions": {"mode": "upsert"}}, "rules": []}
JSON
run_script --dry-run "$T/one.json"
assert_ok
grep -q 'Targets: alpha' "$T/err"
printf '%s\n' 'PASS: single object config'

# One owner in two blocks (also with different case) fails before any API call.
for dup in alpha Alpha; do
  cat > "$T/dup.json" <<JSON
[{"targets": ["alpha"]}, {"targets": ["beta", "$dup"]}]
JSON
  run_script --dry-run "$T/dup.json"
  expect_fail
  expect_no_calls
  [[ "$ERR" == "Error: Owner listed in more than one config block: alpha (blocks 1, 2)" ||
     "$ERR" == "Error: Owner listed in more than one config block: Alpha (blocks 1, 2)" ]]
  # Also when a selection option would hide the duplicate.
  run_script --dry-run --target beta "$T/dup.json"
  expect_fail
  expect_no_calls
done
printf '%s\n' 'PASS: duplicate owners are rejected before any API call'

# --target and --repo select the block that lists the owner, case-insensitively.
for args in "--target beta" "--repo beta/repo" "--target Beta"; do
  # shellcheck disable=SC2086
  run_script --dry-run --verbose $args "$T/two.json"
  assert_ok
  [[ "$(section beta/repo)" == *'can_approve: false → true'* ]]
  [[ "$(section beta/repo)" != *'default:'* ]]
  [[ "$(grep -c 'alpha/repo' "$T/err" || true)" == 0 ]]
done
printf '%s\n' 'PASS: --target and --repo select the block'

# An unlisted owner is accepted with one block and rejected with several.
run_script --dry-run --target gamma "$T/one.json"
assert_ok
grep -q 'Processing: gamma/repo' "$T/err"
run_script --dry-run --target gamma "$T/two.json"
expect_fail
expect_no_calls
run_script --dry-run --repo gamma/repo "$T/two.json"
expect_fail
expect_no_calls
printf '%s\n' 'PASS: unlisted owner handling'

# No owner to process, invalid JSON and an empty array are errors without API calls.
no_owner="Error: No owner to process (no targets in $T/bad.json)"
bad_configs=(
  '{"targets": [], "defaults": {}}'
  '{"defaults": {}}'
  '[{"targets": []}, {"defaults": {}}]'
)
for bad in "${bad_configs[@]}"; do
  printf '%s\n' "$bad" > "$T/bad.json"
  run_script --dry-run "$T/bad.json"
  expect_fail
  expect_no_calls
  [[ "$ERR" == "$no_owner" ]]
done
expected_errors=(
  '[]|Error: Config file has no blocks: @BAD@'
  '[1]|Error: Config block 1 must be an object'
  '{"targets": "alpha"}|Error: Config block 1: targets must be an array of non-empty strings'
  '[{"targets": ["alpha"]}, {"targets": [""]}]|Error: Config block 2: targets must be an array of non-empty strings'
  '{"targets": ["alpha"], "defaults": []}|Error: Config block 1: defaults must be an object and rules must be an array'
  '[{"targets": ["alpha"]}, {"targets": ["beta"], "rules": {}}]|Error: Config block 2: defaults must be an object and rules must be an array'
)
for entry in "${expected_errors[@]}"; do
  printf '%s\n' "${entry%%|*}" > "$T/bad.json"
  expected="${entry#*|}"
  run_script --dry-run "$T/bad.json"
  expect_fail
  expect_no_calls
  [[ "$ERR" == "${expected//@BAD@/$T/bad.json}" ]]
done

# The parser's own message is part of the error, so only the fixed parts are compared.
for bad in '{not json' '{"targets": ["alpha"]} {"targets": ["beta"]}'; do
  printf '%s\n' "$bad" > "$T/bad.json"
  run_script --dry-run "$T/bad.json"
  expect_fail
  expect_no_calls
  [[ "$ERR" == "Error: Invalid JSON in config file: $T/bad.json ("*")" ]]
done
printf '%s\n' 'PASS: empty or invalid configs are rejected'
