#!/usr/bin/env bash
# SessionStart: warn when resuming a session whose prompt cache has expired
# (the first request re-sends the whole context). The warning goes out as
# systemMessage so it reaches the user, not just Claude's context. The resume
# fields appear only for resume/fork with at least one prior response.
set -u

if ! command -v jq >/dev/null 2>&1; then
    echo "session-start: jq not found on PATH; cold-resume warnings are off" >&2
    printf '{"systemMessage":"session-start: jq not found on PATH; cold-resume warnings are off"}\n'
    exit 0
fi

cat | jq -r '
    select(.prompt_cache_likely_expired == true and (.context_tokens // 0) >= 50000)
    | {systemMessage:
        ("Cold resume: \(.context_tokens / 1000 | floor)k tokens to re-cache"
         + (if .estimated_cache_write_usd then " (~$\(.estimated_cache_write_usd * 100 | round / 100))" else "" end)
         + ", idle \(.seconds_since_last_response / 3600 * 10 | floor / 10)h. Consider /compact or a fresh session with a handoff.")}
' 2>/dev/null || true
exit 0
