#!/usr/bin/env bash
# Status check detection, observed through the ruleset that gets created.
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

stub_owner example "[$(repo_json repo)]"
R=repos/example/repo
fixture "GET $R/rulesets?includes_parents=false&per_page=100" '[[]]'

# stub_runs FILE EVENT RUNS_JSON; stub_jobs RUN_ID NAME...
stub_runs() { fixture "GET $R/actions/workflows/$1/runs?event=$2&per_page=5" "{\"workflow_runs\": $3}"; }
stub_jobs() {
  local id=$1
  shift
  fixture "GET $R/actions/runs/$id/jobs" "$(jq -cn '{jobs: [$ARGS.positional[] | {name: .}]}' --args "$@")"
}

stub_workflow repo ci.yml $'name: CI\non: pull_request'
stub_workflow repo target.yml $'name: Target\non:\n  pull_request:\n  pull_request_target:'
stub_workflow repo push.yml $'name: Push\non: push'
stub_workflow repo review.yml $'name: Add Reviewer\non: pull_request'
stub_workflow repo new.yml $'name: Never run\non: pull_request'
# The newest finished run wins over an action_required one.
stub_runs ci.yml pull_request '[{"id":1,"conclusion":"action_required"},{"id":2,"conclusion":"success"}]'
stub_runs target.yml pull_request_target '[{"id":3,"conclusion":null}]'
stub_runs new.yml pull_request '[]'
stub_jobs 2 labeler build finished-ci lint
stub_jobs 3 first second

# detect STATUS_CHECK_OPTIONS_JSON EXPECTED_CONTEXTS
detect() {
  only rulesets "{\"template\": {\"rules\": {\"required_status_checks\": $1}}}"
  run_script --dry-run "$T/config.json"
  assert_ok
  assert_no_mutation
  assert_eq "    [DRY-RUN] rulesets (create): $2" "$(repo_log repo)"
}
detect '{"exclude_patterns": ["reviewer", "labeler"]}' '["finished-ci","first"]'
detect '{"exclude_patterns": ["reviewer", "labeler"], "prefer_finished_jobs": false}' '["build","first"]'
