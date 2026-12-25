#!/usr/bin/env bash
# Ruleset creation and reconciliation.
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

stub_owner example "[$(repo_json repo)]"
R=repos/example/repo
LIST="GET $R/rulesets?includes_parents=false&per_page=100"
OWNED='{"id":2,"name":"master","target":"branch","source_type":"Repository","source":"example/repo"}'
# Inherited and differently named rulesets are not matches.
fixture "$LIST" "[[{\"id\":1,\"name\":\"master\",\"target\":\"branch\",\"source_type\":\"Organization\",\"source\":\"example\"},{\"id\":3,\"name\":\"other\",\"target\":\"branch\",\"source_type\":\"Repository\",\"source\":\"example/repo\"}],[$OWNED]]"
fixture "GET $R/contents/.github/workflows" '[]'
fixture "GET $R/rulesets/2" <<'JSON'
{"name":"master","target":"branch","enforcement":"disabled","conditions":{"ref_name":{"include":["refs/heads/old"],"exclude":[]}},"rules":[{"type":"deletion"},{"type":"pull_request","parameters":{"required_approving_review_count":0,"dismiss_stale_reviews_on_push":false,"extra":true}},{"type":"creation"}],"bypass_actors":[{"actor_id":9,"actor_type":"Team","bypass_mode":"always"},{"actor_id":5,"actor_type":"RepositoryRole","bypass_mode":"always"}]}
JSON
TEMPLATE='{"name":"master","target":"branch","enforcement":"active","conditions":{"ref_name":{"include":["~DEFAULT_BRANCH"],"exclude":[]}},"rules":{"deletion":false,"non_fast_forward":true,"pull_request":{"required_approving_review_count":1,"dismiss_stale_reviews_on_push":true},"copilot_code_review":{"review_on_push":false}}}'
only rulesets "{\"mode\":\"upsert\",\"template\":$TEMPLATE}"

run_script --dry-run "$T/config.json"
assert_ok
assert_no_mutation
assert_eq '    [DRY-RUN] rulesets [master]: update enforcement, conditions, rules, bypass_actors' "$(repo_log repo)"

run_script "$T/config.json"
assert_ok
assert_eq '    rulesets [master]: updated (enforcement, conditions, rules, bypass_actors)' "$(repo_log repo)"
UPDATED='{"bypass_actors":[{"actor_id":9,"actor_type":"Team","bypass_mode":"always"},{"actor_id":5,"actor_type":"RepositoryRole","bypass_mode":"pull_request"}],"conditions":{"ref_name":{"exclude":[],"include":["~DEFAULT_BRANCH"]}},"enforcement":"active","name":"master","rules":[{"parameters":{"dismiss_stale_reviews_on_push":true,"extra":true,"required_approving_review_count":1},"type":"pull_request"},{"type":"creation"},{"type":"non_fast_forward"},{"parameters":{"review_on_push":false},"type":"copilot_code_review"}],"target":"branch"}'
assert_mutations "PUT $R/rulesets/2 $UPDATED"

# The reconciled ruleset is stable.
fixture "GET $R/rulesets/2" "$UPDATED"
run_script "$T/config.json"
assert_ok
assert_no_mutation

# insert never modifies a match; several matches are left alone.
only rulesets "{\"mode\":\"insert\",\"template\":$TEMPLATE}"
run_script "$T/config.json"
assert_ok
assert_no_mutation
fixture "$LIST" "[[$OWNED,$OWNED]]"
run_script "$T/config.json"
assert_ok
assert_no_mutation
assert_eq '    rulesets: multiple matching repository rulesets, skipped' "$(repo_log repo)"

# Creation
fixture "$LIST" '[[]]'
only rulesets "{\"template\":$TEMPLATE}"
run_script "$T/config.json"
assert_ok
assert_no_mutation
assert_eq '    rulesets: no PR workflow, creation skipped' "$(repo_log repo)"

only rulesets "{\"create_if_missing\":false,\"template\":$TEMPLATE}"
run_script "$T/config.json"
assert_ok
assert_no_mutation
assert_eq '    rulesets: no ruleset, creation skipped' "$(repo_log repo)"

rm "$(fixture_file "GET $R/contents/.github/workflows")"
stub_workflow repo ci.yml $'name: CI\non: pull_request'
fixture "GET $R/actions/workflows/ci.yml/runs?event=pull_request&per_page=5" '{"workflow_runs":[{"id":4,"conclusion":"success"}]}'
fixture "GET $R/actions/runs/4/jobs" '{"jobs":[{"name":"build"}]}'
fixture "POST $R/rulesets" '{"id": 11}'
only rulesets "{\"template\":$TEMPLATE}"
CREATE='{"bypass_actors":[{"actor_id":5,"actor_type":"RepositoryRole","bypass_mode":"pull_request"}],"conditions":{"ref_name":{"exclude":[],"include":["~DEFAULT_BRANCH"]}},"enforcement":"active","name":"master","rules":[{"type":"non_fast_forward"},{"parameters":{"dismiss_stale_reviews_on_push":true,"required_approving_review_count":1},"type":"pull_request"},{"parameters":{"required_status_checks":[{"context":"build","integration_id":15368}]},"type":"required_status_checks"},{"parameters":{"review_on_push":false},"type":"copilot_code_review"}],"target":"branch"}'
run_script "$T/config.json"
assert_ok
assert_mutations "POST $R/rulesets $CREATE"
assert_eq '    rulesets: created (ID: 11)' "$(repo_log repo)"

fail_fixture "POST $R/rulesets" 'gh: HTTP 403'
run_script "$T/config.json"
assert_ok
assert_eq '    rulesets: skipped (GitHub Pro required, or a private repository)' "$(repo_log repo)"

# An organization gets the OrganizationAdmin bypass actor.
fixture 'GET users/example' '{"type":"Organization"}'
fixture 'GET orgs/example/repos?per_page=100&type=all&sort=full_name' "[$(repo_json repo)]"
run_script "$T/config.json"
assert_ok
assert_eq '[{"actor_id":null,"actor_type":"OrganizationAdmin","bypass_mode":"pull_request"}]' \
  "$(sed 's/^[^{]*//' "$T/mutations" | jq -c .bypass_actors)"
