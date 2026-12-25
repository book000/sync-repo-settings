#!/usr/bin/env bash
# Requests and messages of repo_settings, workflow_permissions, actions_variables, actions_policies and copilot_code_review.
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

stub_owner example "[$(repo_json repo)]"
R=repos/example/repo

# apply EXPECTED_LOG [MUTATION...]: dry run sends nothing; the real run sends exactly the mutations.
apply() {
  local expected=$1
  shift
  run_script --dry-run "$T/config.json"
  assert_ok
  assert_no_mutation
  run_script "$T/config.json"
  assert_ok
  assert_mutations "$@"
  assert_eq "$expected" "$(repo_log repo)"
}

# repo_settings
only repo_settings '{"values": {"has_wiki": false, "has_issues": true, "squash_merge_commit_title": "PR_TITLE"}}'
fixture "GET $R" '{"has_wiki": true, "has_issues": true, "squash_merge_commit_title": null}'
apply '    repo_settings: done' \
  "PATCH $R -F has_issues=true -F has_wiki=false -f squash_merge_commit_title=PR_TITLE"
run_script --dry-run "$T/config.json"
assert_eq '    [DRY-RUN] repo_settings (upsert): has_wiki: true → false squash_merge_commit_title:  → PR_TITLE' "$(repo_log repo)"
fixture "GET $R" '{"has_wiki": false, "has_issues": true, "squash_merge_commit_title": "PR_TITLE"}'
apply ''
fixture "GET $R" '{}'
fail_fixture "PATCH $R" 'HTTP 422'
apply '    repo_settings: error' "PATCH $R -F has_issues=true -F has_wiki=false -f squash_merge_commit_title=PR_TITLE"

# workflow_permissions
only workflow_permissions '{"values": {"default_workflow_permissions": "read", "can_approve_pull_request_reviews": false}}'
fixture "GET $R/actions/permissions/workflow" '{"default_workflow_permissions":"write","can_approve_pull_request_reviews":true}'
apply '    workflow_permissions: done' \
  "PUT $R/actions/permissions/workflow -f default_workflow_permissions=read -F can_approve_pull_request_reviews=false"
only workflow_permissions '{}'
apply ''

# actions_variables: A is missing, B differs, C is equal.
only actions_variables '{"mode": "upsert", "values": {"A": "1", "B": "2", "C": "3"}}'
fail_fixture "GET $R/actions/variables/A" 'HTTP 404'
fixture "GET $R/actions/variables/B" '{"value": "old"}'
fixture "GET $R/actions/variables/C" '{"value": "3"}'
apply '    actions_variables: created A
    actions_variables: updated B' \
  "POST $R/actions/variables -f name=A -f value=1" \
  "PATCH $R/actions/variables/B -f value=2"
only actions_variables '{"mode": "insert", "values": {"A": "1", "B": "2"}}'
apply '    actions_variables: created A' "POST $R/actions/variables -f name=A -f value=1"
fail_fixture "POST $R/actions/variables" 'HTTP 500'
apply '    actions_variables (A): creation error' "POST $R/actions/variables -f name=A -f value=1"

# actions_policies
LIST="GET $R/actions/policies?per_page=100&has_parents=false"
POLICY='{"name":"p","enforcement":"active","rules":[{"type":"restrict_action_events","parameters":{"allowed_events":["push","fork"]}}]}'
BODY='{"enforcement":"active","name":"p","rules":[{"parameters":{"allowed_events":["push","fork"]},"type":"restrict_action_events"}]}'
only actions_policies "{\"mode\": \"upsert\", \"values\": [$POLICY]}"
fixture "$LIST" '{"policies": []}'
apply '    actions_policies: created "p"' "POST $R/actions/policies $BODY"
# Same policy with another event order: no request.
fixture "$LIST" '{"policies": [{"id": 7, "name": "p", "enforcement": "active", "rules": [{"type":"restrict_action_events","parameters":{"allowed_events":["fork","push"]}}]}]}'
apply ''
fixture "$LIST" '{"policies": [{"id": 7, "name": "p", "enforcement": "disabled", "rules": []}]}'
apply '    actions_policies: updated "p"' "PUT $R/actions/policies/7 $BODY"
fail_fixture "PUT $R/actions/policies/7" 'gh: HTTP 403'
apply '    actions_policies: skipped (HTTP 403, Administration permission required)' "PUT $R/actions/policies/7 $BODY"
# insert leaves a repository with any policy alone.
only actions_policies "{\"mode\": \"insert\", \"values\": [$POLICY]}"
fixture "$LIST" '{"policies": [{"id": 8, "name": "other", "enforcement": "active", "rules": []}]}'
apply ''
fail_fixture "$LIST" 'gh: HTTP 404'
apply '    actions_policies: skipped (cannot list policies; Administration permission may be missing)'
fail_fixture "$LIST" 'gh: HTTP 500'
apply '    actions_policies: failed to list policies - gh: HTTP 500'

# copilot_code_review: ruleset 1 lacks the rule, 2 differs, 3 already matches.
only copilot_code_review '{"mode": "upsert", "values": {"review_on_push": false, "review_draft_pull_requests": true}}'
fixture "GET $R/rulesets" '[{"id":1},{"id":2},{"id":3}]'
ruleset() { printf '{"name":"r%s","target":"branch","enforcement":"active","conditions":{},"bypass_actors":[],"rules":%s}' "$1" "$2"; }
WANT='{"parameters":{"review_draft_pull_requests":true,"review_on_push":false},"type":"copilot_code_review"}'
fixture "GET $R/rulesets/1" "$(ruleset 1 '[{"type":"deletion"}]')"
fixture "GET $R/rulesets/2" "$(ruleset 2 '[{"type":"copilot_code_review","parameters":{"review_on_push":true,"review_draft_pull_requests":true}}]')"
fixture "GET $R/rulesets/3" "$(ruleset 3 "[$WANT]")"
put() { printf 'PUT %s/rulesets/%s {"bypass_actors":[],"conditions":{},"enforcement":"active","name":"r%s","rules":[%s],"target":"branch"}' "$R" "$1" "$1" "$2"; }
apply '    copilot_code_review [r1]: added
    copilot_code_review [r2]: updated' "$(put 1 "{\"type\":\"deletion\"},$WANT")" "$(put 2 "$WANT")"
only copilot_code_review '{"mode": "insert", "values": {"review_on_push": false, "review_draft_pull_requests": true}}'
apply '    copilot_code_review [r1]: added' "$(put 1 "{\"type\":\"deletion\"},$WANT")"
fixture "GET $R/rulesets" '[]'
apply ''
