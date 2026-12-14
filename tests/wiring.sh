#!/usr/bin/env bash
# settings.json and scripts/ must agree: every hook command is the
# `bash ~/.claude/scripts/NAME.sh` form and names an existing script, every
# script is wired, and each runs under the event and matcher listed below. A
# new script needs a row here, so its wiring is a decision, not an accident.
set -u

root=$(cd -- "$(dirname -- "$0")/.." && pwd)
settings="$root/settings.json"
fail=0

# script;event;matcher ("-" for none). The status line is its own event.
expected='commit-msg-check.sh;PreToolUse;Bash
secret-guard.sh;PreToolUse;Bash
voice-reminder.sh;PreToolUse;Write|Edit
format-on-edit.sh;PostToolUse;Write|Edit
no-em-dash.sh;PostToolUse;Write|Edit
session-start.sh;SessionStart;-
statusline.sh;statusLine;-'

# event;matcher;command, one per wired command
wired=$(jq -r '
    (.hooks | to_entries[] | .key as $e | .value[] | (.matcher // "-") as $m
        | .hooks[] | [$e, $m, .command] | join(";")),
    ("statusLine;-;" + .statusLine.command)' "$settings")

actual=""
while IFS=';' read -r event matcher command; do
    case "$command" in
        "bash ~/.claude/scripts/"*.sh) ;;
        *)
            echo "settings.json runs '$command' under $event; hook commands must be 'bash ~/.claude/scripts/NAME.sh'"
            fail=1
            continue
            ;;
    esac
    name=${command#bash ~/.claude/scripts/}
    [ -f "$root/scripts/$name" ] || {
        echo "settings.json runs scripts/$name, which does not exist"
        fail=1
    }
    actual="$actual$name;$event;$matcher
"
done <<EOF
$wired
EOF

# Compare as sets: order in settings.json is free.
check() {
    printf '%s\n' "$1" | while IFS= read -r row; do
        [ -n "$row" ] || continue
        printf '%s\n' "$2" | grep -Fxq -- "$row" || echo "$row"
    done
}
missing=$(check "$expected" "$actual")
unexpected=$(check "$actual" "$expected")
if [ -n "$missing" ]; then
    printf 'expected but not wired (script;event;matcher):\n%s\n' "$missing"
    fail=1
fi
if [ -n "$unexpected" ]; then
    printf 'wired but not in the expected table of tests/wiring.sh:\n%s\n' "$unexpected"
    fail=1
fi

for file in "$root"/scripts/*.sh; do
    name=$(basename -- "$file")
    printf '%s\n' "$actual" | grep -q "^$name;" || {
        echo "scripts/$name is not wired in settings.json"
        fail=1
    }
done

# Piped `env | ...` is denied through the bare `env` rule: each side of a pipe
# is matched on its own, so the rule must stay.
jq -e '.permissions.deny | index("Bash(env)")' "$settings" >/dev/null || {
    echo 'permissions.deny lost Bash(env)'
    fail=1
}

# Curl-to-shell is caught by denying a shell that reads its script from stdin:
# the pipe is split before matching, so a `curl * | sh` rule can never fire.
for rule in 'Bash(sh)' 'Bash(sh -s*)' 'Bash(bash)' 'Bash(bash -s*)' 'Bash(zsh -s*)'; do
    jq -e --arg r "$rule" '.permissions.deny | index($r)' "$settings" >/dev/null || {
        echo "permissions.deny lost $rule"
        fail=1
    }
done
if jq -e '.permissions.deny[] | select(test("^Bash\\((curl|wget) .*[|]"))' "$settings" >/dev/null; then
    echo 'permissions.deny holds a piped curl or wget rule, which cannot fire'
    fail=1
fi

# Object keys stay alphabetical ("$schema" first) so diffs stay small. Arrays
# are exempt: order is meaningful in deny carve-outs and hook commands.
jq -e '[.. | objects | keys_unsorted - ["$schema"] | . == sort] | all' "$settings" >/dev/null || {
    echo 'settings.json object keys are not alphabetical'
    fail=1
}

[ "$fail" -eq 0 ] && echo "wiring ok"
exit "$fail"
