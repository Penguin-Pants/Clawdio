#!/usr/bin/env bash
# Gate for the required check `codex-ok`. Passes when Codex reviewed the head commit,
# left no unresolved findings and gave a thumbs-up newer than that commit.
#   codex-gate.sh decide COMMENTS.json REACTIONS.json HEAD_SHA HEAD_DATE
#   codex-gate.sh run          (needs GH_TOKEN, REPO, PR, HEAD_SHA, ACTION)
set -euo pipefail

BOT='chatgpt-codex-connector[bot]'
TIMEOUT_SECONDS="${TIMEOUT_SECONDS:-3600}"
POLL_SECONDS="${POLL_SECONDS:-30}"

# Prints PASS, WAIT:<reason> or FAIL:<reason>.
decide() {
  local comments="$1" reactions="$2" head_sha="$3" head_date="$4"
  local body json sha status unresolved thumbs
  body=$(jq -r --arg bot "$BOT" '
    [.[] | select(.user.login == $bot and (.body | contains("codex-review-state:v1")))]
    | sort_by(.updated_at) | last | .body // empty' "$comments")
  [ -n "$body" ] || { echo "WAIT:no Codex review comment yet"; return; }
  json=$(printf '%s\n' "$body" | sed -n 's/.*codex-review-state:v1 \(.*\) -->.*/\1/p' | head -1)
  sha=$(printf '%s' "$json" | jq -r '.code_review.commit_sha // empty' 2>/dev/null || true)
  status=$(printf '%s' "$json" | jq -r '.code_review.status // empty' 2>/dev/null || true)
  unresolved=$(printf '%s' "$json" | jq -r '.code_review.has_unresolved_findings | tostring' 2>/dev/null || true)
  [ "$sha" = "$head_sha" ] || { echo "WAIT:Codex has not reviewed the head commit"; return; }
  [ "$status" = completed ] || { echo "WAIT:Codex review is $status"; return; }
  [ "$unresolved" = false ] || { echo "FAIL:Codex has unresolved findings"; return; }
  thumbs=$(jq -r --arg bot "$BOT" --arg d "$head_date" '
    [.[] | select(.user.login == $bot and .content == "+1" and .created_at > $d)] | length' "$reactions")
  [ "$thumbs" -gt 0 ] || { echo "WAIT:no Codex thumbs-up after the head commit yet"; return; }
  echo PASS
}

run() {
  local tmp deadline result head_date
  tmp=$(mktemp -d)
  head_date=$(gh api "repos/$REPO/commits/$HEAD_SHA" --jq .commit.committer.date)
  case "$ACTION" in
    opened | ready_for_review) ;; # Codex reviews these by itself.
    *) gh api -X POST "repos/$REPO/issues/$PR/comments" -f body='@codex review' >/dev/null \
         || echo "::warning::Could not post '@codex review'. Comment it by hand." ;;
  esac
  deadline=$((SECONDS + TIMEOUT_SECONDS))
  while :; do
    gh api --paginate "repos/$REPO/issues/$PR/comments?per_page=100" | jq -s 'add // []' >"$tmp/comments.json"
    gh api --paginate "repos/$REPO/issues/$PR/reactions?per_page=100" | jq -s 'add // []' >"$tmp/reactions.json"
    result=$(decide "$tmp/comments.json" "$tmp/reactions.json" "$HEAD_SHA" "$head_date")
    echo "codex-gate: $result"
    case "$result" in
      PASS) return 0 ;;
      FAIL:*) echo "::error::${result#FAIL:}. Fix them, push, and the job reruns."; return 1 ;;
    esac
    [ "$SECONDS" -lt "$deadline" ] || break
    sleep "$POLL_SECONDS"
  done
  echo "::error::Codex did not finish within $((TIMEOUT_SECONDS / 60)) minutes. Comment '@codex review' or review by hand, then rerun this job."
  return 1
}

case "${1:-}" in
  decide) shift; decide "$@" ;;
  run) run ;;
  *) echo "usage: $0 decide COMMENTS REACTIONS HEAD_SHA HEAD_DATE | run" >&2; exit 2 ;;
esac
