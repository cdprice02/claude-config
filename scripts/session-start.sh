#!/usr/bin/env bash
# SessionStart: warn when resuming a session whose prompt cache has expired
# (the first request re-sends the whole context). The warning goes out as
# systemMessage so it reaches the user, not just Claude's context. The resume
# fields appear only for resume/fork with at least one prior response.
set -u

warn() {
    echo "session-start: $1; cold-resume warnings are off" >&2
    printf '{"systemMessage":"session-start: %s; cold-resume warnings are off"}\n' "$1"
    exit 0
}

command -v jq >/dev/null 2>&1 || warn "jq not found on PATH"

out=$(jq -r '
    select(.prompt_cache_likely_expired == true and (.context_tokens // 0) >= 50000)
    | {systemMessage:
        ("Cold resume: \(.context_tokens / 1000 | floor)k tokens to re-cache"
         + (if .estimated_cache_write_usd then " (~$\(.estimated_cache_write_usd * 100 | round / 100))" else "" end)
         + ", idle \(.seconds_since_last_response / 3600 * 10 | floor / 10)h. Consider /compact or a fresh session with a handoff.")}
' 2>/dev/null) || warn "jq could not read the hook input"
[ -z "$out" ] || printf '%s\n' "$out"
exit 0
