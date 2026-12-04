#!/usr/bin/env bash
# Tests the decision logic of codex-gate.sh with generated fixtures.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
bot='chatgpt-codex-connector[bot]'
head=aaaaaaaa
date='2026-01-01T00:00:00Z'
fails=0

comment() { # sha status unresolved
  jq -n --arg b "$bot" --arg sha "$1" --arg st "$2" --argjson un "$3" '[{
    user: {login: $b}, updated_at: "2026-01-01T00:01:00Z",
    body: ("<!-- codex-pull-request-review-summary -->\n<!-- codex-review-state:v1 " +
      ({code_review: {commit_sha: $sha, status: $st, has_any_findings: $un, has_unresolved_findings: $un}} | tojson) + " -->\n")}]'
}
thumb() { jq -n --arg b "$bot" --arg d "$1" '[{user: {login: $b}, content: "+1", created_at: $d}]'; }

expect() { # name expected comments reactions
  local got
  echo "$3" >"$tmp/c.json"; echo "$4" >"$tmp/r.json"
  got=$("$here/codex-gate.sh" decide "$tmp/c.json" "$tmp/r.json" "$head" "$date")
  if [ "$got" = "$2" ] || { [[ "$2" == *: ]] && [[ "$got" == "$2"* ]]; }; then echo "ok   $1"; else echo "FAIL $1: got '$got'"; fails=$((fails + 1)); fi
}

fresh=$(thumb '2026-01-01T00:02:00Z')
stale=$(thumb '2025-12-31T00:00:00Z')
expect "pass: reviewed, clean, fresh thumbs-up" PASS "$(comment $head completed false)" "$fresh"
expect "wait: no Codex comment" "WAIT:no Codex review comment yet" '[]' '[]'
expect "wait: review of an older commit" "WAIT:Codex has not reviewed the head commit" "$(comment bbbbbbbb completed false)" "$fresh"
expect "wait: review still running" "WAIT:Codex review is running" "$(comment $head running null)" '[]'
expect "fail: unresolved findings" "FAIL:Codex has unresolved findings" "$(comment $head completed true)" "$fresh"
expect "wait: no thumbs-up" "WAIT:no Codex thumbs-up after the head commit yet" "$(comment $head completed false)" '[]'
expect "wait: stale thumbs-up from an older commit" "WAIT:no Codex thumbs-up after the head commit yet" "$(comment $head completed false)" "$stale"
other=$(jq -n '[{user: {login: "someone"}, content: "+1", created_at: "2026-01-01T00:02:00Z"}]')
expect "wait: thumbs-up from another user" "WAIT:no Codex thumbs-up after the head commit yet" "$(comment $head completed false)" "$other"
[ "$fails" -eq 0 ] || { echo "$fails failed"; exit 1; }
echo "all passed"
