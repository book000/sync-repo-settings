#!/usr/bin/env bash
# Shared helpers: runs the real apply-settings.sh against a stubbed gh. Source it from tests/test-*.sh.
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
mkdir "$T/bin" "$T/fixtures" "$T/tmp"
export STUB_DIR="$T"
unset BASH_ENV
unset -f gh 2>/dev/null || true

# Calls without a fixture fail and are recorded as unexpected, except mutations, which succeed.
cat > "$T/bin/gh" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
[[ "$1" == api ]] || { echo "gh $*" >> "$STUB_DIR/unexpected"; exit 1; }
shift
method="" path="" input=false
fields=()
while [[ $# -gt 0 ]]; do
  case $1 in
    -H) shift 2 ;;
    --paginate|--slurp) shift ;;
    -X|--method) method=$2; shift 2 ;;
    -f|-F) fields+=("$1 $2"); shift 2 ;;
    --input) input=true; shift 2 ;;
    *) path=$1; shift ;;
  esac
done
if [[ -z "$method" ]]; then
  if [[ ${#fields[@]} -gt 0 || $input == true ]]; then method=POST; else method=GET; fi
fi
path=${path#https://api.github.com}
path=${path#/}
key="$method $path"
file="$STUB_DIR/fixtures/$(printf '%s' "$key" | tr -c 'A-Za-z0-9._-' '_')"
echo "$key" >> "$STUB_DIR/calls"
if [[ $method != GET ]]; then
  line=$key
  [[ ${#fields[@]} -eq 0 ]] || line+=" ${fields[*]}"
  [[ $input == false ]] || line+=" $(jq -cS .)"
  echo "$line" >> "$STUB_DIR/mutations"
fi
if [[ -f "$file.fail" ]]; then cat "$file.fail" >&2; exit 1; fi
if [[ -f "$file" ]]; then cat "$file"; exit 0; fi
[[ $method != GET ]] || { echo "$key" >> "$STUB_DIR/unexpected"; exit 1; }
echo '{}'
STUB
chmod +x "$T/bin/gh"

fixture_file() { printf '%s/fixtures/%s' "$T" "$(printf '%s' "$1" | tr -c 'A-Za-z0-9._-' '_')"; }
# fixture "METHOD path" [JSON]: response body, from the argument or stdin.
fixture() { if [[ $# -gt 1 ]]; then printf '%s\n' "$2"; else cat; fi > "$(fixture_file "$1")"; }
# fail_fixture "METHOD path" MESSAGE: the call exits 1 with MESSAGE on stderr.
fail_fixture() { printf '%s\n' "$2" > "$(fixture_file "$1").fail"; }

REPOS_QUERY='per_page=100&type=owner&sort=full_name'

# stub_owner OWNER REPOS_JSON: a user account with the given repository list.
stub_owner() {
  fixture "GET users/$1" '{"type":"User"}'
  fixture "GET users/$1/repos?$REPOS_QUERY" "$2"
}

# repo_json NAME [JSON overrides]
repo_json() {
  local extra=${2:-}
  [[ -n "$extra" ]] || extra='{}'
  jq -cn --arg name "$1" --argjson extra "$extra" \
    '{name: $name, full_name: ("example/" + $name), owner: {login: "example"}, archived: false, fork: false,
      is_template: false, visibility: "public", language: "Shell"} + $extra'
}

# stub_workflow REPO FILE CONTENT: adds the file to the repository's .github/workflows.
stub_workflow() {
  local dir="GET repos/example/$1/contents/.github/workflows" list
  list=$(cat "$(fixture_file "$dir")" 2>/dev/null || echo '[]')
  fixture "$dir" "$(jq -c --arg name "$2" '. + [{name: $name}]' <<< "$list")"
  fixture "$dir/$2" "$(jq -cn --arg content "$(printf '%s\n' "$3" | base64)" '{content: $content}')"
}

# only KEY JSON: config that manages a single setting for the owner "example".
only() {
  jq -n --arg key "$1" --argjson value "$2" '{targets: ["example"], defaults: {($key): $value}, rules: []}' > "$T/config.json"
}

# run_script ARGS...: sets RC, OUT and ERR; clears the recorded calls first.
run_script() {
  : > "$T/calls"
  : > "$T/mutations"
  : > "$T/unexpected"
  RC=0
  PATH="$T/bin:$PATH" TMPDIR="$T/tmp" bash "$ROOT/apply-settings.sh" "$@" > "$T/out" 2> "$T/err" || RC=$?
  # shellcheck disable=SC2034  # read by the tests
  OUT=$(cat "$T/out")
  ERR=$(cat "$T/err")
  [[ " $* " != *" --dry-run "* && " $* " != *" -n "* ]] || assert_no_mutation
}

fail() {
  printf 'FAIL (%s:%s): %s\n' "$(basename "${BASH_SOURCE[-1]}")" "${BASH_LINENO[-2]}" "$1" >&2
  printf -- '--- stderr of the last run ---\n%s\n' "${ERR:-}" >&2
  exit 1
}
assert_eq() { [[ "$2" == "$1" ]] || fail "expected:"$'\n'"$1"$'\n'"actual:"$'\n'"$2"; }
assert_no_unexpected_calls() { assert_eq "" "$(cat "$T/unexpected")"; }
assert_no_mutation() { assert_eq "" "$(cat "$T/mutations")"; }
assert_ok() { [[ $RC == 0 ]] || fail "exit status $RC"; assert_no_unexpected_calls; }
# assert_mutations [LINE...]: the exact mutating requests in order.
assert_mutations() { assert_eq "$(printf '%s\n' "$@")" "$(cat "$T/mutations")"; }
# repo_log REPO: the log lines of one repository.
repo_log() {
  awk -v start="Processing: example/$1" '$0 == start {on=1; next} $0 == "" {on=0} on' "$T/err"
}
