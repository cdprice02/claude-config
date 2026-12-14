#!/usr/bin/env bash
# Every script a settings.json hook or the status line runs must exist, and
# every script under scripts/ must be wired in, so neither a rename nor a new
# script goes dead silently.
set -u

root=$(cd -- "$(dirname -- "$0")/.." && pwd)
fail=0

commands=$(jq -r '[.hooks[][].hooks[].command, .statusLine.command] | .[]' "$root/settings.json")

# shellcheck disable=SC2088 # a literal ~ in settings.json, not a path to expand
referenced=$(printf '%s\n' "$commands" | grep -oE '~/\.claude/scripts/[A-Za-z0-9._-]+' | sed 's|^~/\.claude/||' | sort -u)

for ref in $referenced; do
    if [ ! -f "$root/$ref" ]; then
        echo "settings.json runs $ref, which does not exist"
        fail=1
    fi
done

for file in "$root"/scripts/*.sh; do
    rel="scripts/$(basename -- "$file")"
    if ! printf '%s\n' "$referenced" | grep -Fxq "$rel"; then
        echo "$rel is not referenced by any hook or the status line in settings.json"
        fail=1
    fi
done

[ "$fail" -eq 0 ] && echo "wiring ok"
exit "$fail"
