#!/usr/bin/env bash
# PreToolUse (Bash): block commands that would print a secret into the
# transcript. Patterns match command text only, so this is a tripwire for
# honest mistakes, not a boundary. Exit 2 blocks the call and tells Claude why.
set -eu

command -v jq >/dev/null 2>&1 || exit 0

cmd=$(jq -r '.tool_input.command // empty')
[ -n "$cmd" ] || exit 0

block() {
    echo "Blocked: $1. Do not print secrets; test that a variable is set with [ -n \"\${NAME:-}\" ] instead." >&2
    exit 2
}

has() { printf '%s' "$cmd" | grep -Eiq -- "$1"; }

# A command word: at the start, or after a separator or opening bracket.
sep='(^|[;&|(`]|\$\()[[:space:]]*'

has "${sep}printenv([[:space:]]|\$)" && block "printenv prints the environment"

has "${sep}(env|set|export -p)[[:space:]]*\|.*(token|secret|key|pass|pat\b|cred)" \
    && block "environment filtered for secrets"

# Only the arguments of the echo or printf itself, up to the next separator.
printers=$(printf '%s' "$cmd" | grep -oEi "${sep}(echo|printf)[[:space:]][^;&|]*" || true)
if [ -n "$printers" ]; then
    # shellcheck disable=SC2016 # grep pattern, not shell
    names=$(printf '%s' "$printers" | grep -oE '\$\{?[A-Za-z_][A-Za-z0-9_]*' | tr -d '${' || true)
    for name in $names; do
        upper=$(printf '%s' "$name" | tr '[:lower:]' '[:upper:]')
        if printf '%s' "$upper" | grep -Eq 'TOKEN|SECRET|PASSWORD|PASSWD|CREDENTIAL|APIKEY|(^|_)(KEY|PAT)(_|$)'; then
            block "echo or printf of \$$name"
        fi
    done
fi

creds='(\.ssh/(id_[a-z0-9]+|[a-z0-9_]*_key)|\.aws/credentials|\.config/gh/hosts\.yml|sops/age/keys\.txt|\.gnupg/|\.netrc|\.pem([[:space:]]|$))'
readers='(cat|bat|less|more|head|tail|tac|xxd|od|strings|base64|nl|cp|grep|rg)'
has "${sep}${readers}[[:space:]].*${creds}" && block "reads a credential file"

exit 0
