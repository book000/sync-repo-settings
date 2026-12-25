#!/usr/bin/env bash
# Options, usage errors, temp files and Markdown output.
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

run_script --help
assert_ok
assert_eq "Usage: $ROOT/apply-settings.sh [OPTIONS] [CONFIG_FILE]" "$(head -n 1 "$T/out")"
run_script --nope
assert_eq 1 "$RC"
assert_eq 'Unknown option: --nope' "$ERR"
run_script "$T/missing.json"
assert_eq 1 "$RC"
assert_eq "Error: Config file not found: $T/missing.json" "$ERR"

# One pending change in each of the six settings: a dry run reports all and sends nothing.
R=repos/example/repo
stub_owner example "[$(repo_json repo),$(repo_json untouched)]"
fixture "GET $R" '{"has_wiki": true}'
fixture "GET $R/actions/permissions/workflow" '{"default_workflow_permissions":"read","can_approve_pull_request_reviews":true}'
fail_fixture "GET $R/actions/variables/V" 'HTTP 404'
fixture "GET $R/actions/policies?per_page=100&has_parents=false" '{"policies": []}'
fixture "GET $R/rulesets?includes_parents=false&per_page=100" '[[{"id":1,"name":"master","target":"branch","source_type":"Repository","source":"example/repo"}]]'
fixture "GET $R/rulesets" '[{"id":1}]'
fixture "GET $R/rulesets/1" '{"name":"master","target":"branch","enforcement":"disabled","rules":[]}'
cat > "$T/config.json" <<'JSON'
{"targets": ["example"],
 "defaults": {
   "repo_settings": {"values": {"has_wiki": false}},
   "workflow_permissions": {"values": {"default_workflow_permissions": "write"}},
   "actions_variables": {"values": {"V": "x"}},
   "actions_policies": {"values": [{"name": "p"}]},
   "rulesets": {"template": {"rules": {"required_status_checks": {"detection": "none"}}}},
   "copilot_code_review": {}
 },
 "rules": [{"name": "one", "filter": {"name_in": ["repo"]}}]}
JSON
for option in --repo -r; do
  run_script -n -m "$option" example/repo "$T/config.json"
  assert_ok
  assert_no_mutation
  assert_eq '## Settings to be applied

### example

#### example/repo
> Applied rules: one

  - **repo_settings** (upsert): has_wiki: true → false
  - **workflow_permissions** (upsert): default: read → write
  - **actions_variables** (upsert): V=x (new)
  - **actions_policies** (upsert): create "p"
  - **rulesets** [master]: update enforcement, conditions, rules, bypass_actors
  - **copilot_code_review** [master]: will be added' "$OUT"
done
# A real run that creates a policy uses two temporary files; none may remain.
only actions_policies '{"values": [{"name": "p"}]}'
run_script --repo example/repo "$T/config.json"
assert_ok
assert_eq '' "$(ls -A "$T/tmp")"

# Markdown lists changes only for a dry run.
only actions_variables '{"values": {"V": "x"}}'
run_script -m --repo example/repo "$T/config.json"
assert_ok
assert_eq '## Settings to be applied

### example' "$OUT"
