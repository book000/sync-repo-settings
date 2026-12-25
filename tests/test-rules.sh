#!/usr/bin/env bash
# Rule filters, rule order, _all and skip protection.
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

# expect_matched REPOS FILTER_JSON: the repositories whose rule matched.
expect_matched() {
  local matched
  jq -n --argjson filter "$2" '{targets: ["example"], defaults: {}, rules: [{name: "r", filter: $filter, settings: {}}]}' > "$T/config.json"
  run_script --dry-run --verbose "$T/config.json"
  assert_ok
  assert_no_mutation
  matched=$(awk '/^Processing: /{repo=$2} /Rule applied: r$/{sub("example/", "", repo); print repo}' "$T/err" | paste -sd ' ')
  assert_eq "$1" "$matched"
}

stub_owner example "[$(repo_json plain),$(repo_json odd '{"archived":true,"fork":true,"is_template":true,"visibility":"private","language":null}')]"
stub_workflow plain ci.yml 'on: pull_request'
fail_fixture 'GET repos/example/odd/contents/.github/workflows' 'HTTP 404'

expect_matched 'plain odd' '{}'
for key in is_archived is_fork is_template; do
  expect_matched 'odd' "{\"$key\": true}"
  expect_matched 'plain' "{\"$key\": false}"
done
expect_matched 'odd' '{"visibility": "private"}'
expect_matched 'plain' '{"language": "Shell"}'
expect_matched 'plain' '{"name_pattern": "^pl"}'
expect_matched 'odd' '{"name_in": ["odd"]}'
expect_matched 'plain' '{"name_not_in": ["odd"]}'
expect_matched 'plain' '{"has_pr_workflow": true}'
expect_matched 'odd' '{"has_pr_workflow": false}'
expect_matched '' '{"is_fork": true, "name_in": ["plain"]}'

# Later rules win, except over a skip; _all reaches every setting.
stub_owner example "[$(repo_json plain)]"
fixture 'GET repos/example/plain/actions/permissions/workflow' '{"default_workflow_permissions":"read","can_approve_pull_request_reviews":false}'
cat > "$T/config.json" <<'JSON'
{"targets": ["example"],
 "defaults": {
   "repo_settings": {"mode": "skip", "values": {"has_issues": false}},
   "workflow_permissions": {"mode": "insert", "values": {"default_workflow_permissions": "write", "can_approve_pull_request_reviews": false}},
   "actions_variables": {"mode": "skip"},
   "actions_policies": {"mode": "skip"},
   "rulesets": {"mode": "skip"},
   "copilot_code_review": {"mode": "skip"}
 },
 "rules": [
   {"settings": {"_all": {"mode": "upsert"}}},
   {"settings": {"workflow_permissions": {"values": {"default_workflow_permissions": "read", "can_approve_pull_request_reviews": true}}}},
   {"settings": {"workflow_permissions": {"values": {"default_workflow_permissions": "write"}}}}
 ]}
JSON
run_script --dry-run --verbose "$T/config.json"
assert_ok
assert_no_mutation
assert_eq '  [DEBUG] Rule applied: unnamed
  [DEBUG] Rule applied: unnamed
  [DEBUG] Rule applied: unnamed
  [DEBUG] repo_settings: skipped
    [DRY-RUN] workflow_permissions (upsert): default: read → write can_approve: false → true
  [DEBUG] actions_variables: skipped
  [DEBUG] actions_policies: skipped
  [DEBUG] rulesets: skipped
  [DEBUG] copilot_code_review: skipped' "$(repo_log plain)"
