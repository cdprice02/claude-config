#!/usr/bin/env bash
# Feeds each hook a sample tool-call JSON on stdin and checks its exit code and
# message. Run from anywhere: paths resolve from this file. Needs jq and
# python3, like the hooks themselves.
set -u

root=$(cd -- "$(dirname -- "$0")/.." && pwd)
scripts="$root/scripts"
tmp=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$tmp"' EXIT

emdash=$(printf '\342\200\224')
fail=0
count=0

# expect NAME SCRIPT EXIT SUBSTRING INPUT
# SUBSTRING must appear in stderr+stdout; empty means no output expected.
expect() {
    name=$1 script=$2 want=$3 needle=$4 input=$5
    count=$((count + 1))
    out=$(printf '%s' "$input" | bash "$scripts/$script" 2>&1)
    got=$?
    ok=1
    [ "$got" -eq "$want" ] || ok=0
    if [ -n "$needle" ]; then
        case "$out" in *"$needle"*) ;; *) ok=0 ;; esac
    else
        [ -z "$out" ] || ok=0
    fi
    if [ "$ok" -eq 0 ]; then
        fail=$((fail + 1))
        printf 'FAIL %s: exit %s (want %s), output: %s\n' "$name" "$got" "$want" "$out"
    else
        printf 'ok   %s\n' "$name"
    fi
}

bash_input() { jq -n --arg c "$1" '{tool_input: {command: $c}}'; }
edit_input() { jq -n --arg f "$1" --arg s "$2" '{tool_input: {file_path: $f, new_string: $s}}'; }

# commit-msg-check
expect "commit: short message passes" commit-msg-check.sh 0 "" \
    "$(bash_input 'git commit -m "feat: add thing"')"
expect "commit: non-commit command passes" commit-msg-check.sh 0 "" \
    "$(bash_input 'git status')"
long=$(printf 'x%.0s' $(seq 1 80))
expect "commit: long subject blocked" commit-msg-check.sh 2 "subject is 86 chars" \
    "$(bash_input "git commit -m \"feat: $long\"")"
expect "commit: long body blocked" commit-msg-check.sh 2 "body is 4 lines" \
    "$(bash_input 'git commit -m "feat: x" -m "a
b
c
d"')"
expect "commit: trailer lines not counted" commit-msg-check.sh 0 "" \
    "$(bash_input 'git commit -m "feat: x" -m "a
Co-Authored-By: Claude <noreply@anthropic.com>"')"
expect "commit: em-dash blocked" commit-msg-check.sh 2 "em-dash" \
    "$(bash_input "git commit -m \"feat: a ${emdash} b\"")"

# no-em-dash
expect "em-dash: clean edit passes" no-em-dash.sh 0 "" \
    "$(edit_input /tmp/a.md 'plain text')"
expect "em-dash: written dash rejected" no-em-dash.sh 2 "Em-dash written" \
    "$(edit_input /tmp/a.md "a ${emdash} b")"
expect "em-dash: memory index exempt" no-em-dash.sh 0 "" \
    "$(edit_input /home/u/.claude/projects/p/memory/MEMORY.md "a ${emdash} b")"

# secret-guard
# shellcheck disable=SC2016 # sample commands, deliberately unexpanded
for c in 'echo $GITHUB_TOKEN' 'echo "${AWS_SECRET_ACCESS_KEY}"' 'printf "%s" $API_KEY' \
    'printenv' 'printenv HOME' 'env | grep -i token' 'cd x && env | grep -i secret' \
    'cat ~/.aws/credentials' 'cat ~/.ssh/id_ed25519' 'head -c 40 ~/.config/gh/hosts.yml' \
    'cat ~/.config/sops/age/keys.txt' 'cat cert.pem'; do
    expect "secret-guard: blocks $c" secret-guard.sh 2 "Blocked" "$(bash_input "$c")"
done
# shellcheck disable=SC2016 # sample commands, deliberately unexpanded
for c in 'echo hello' 'echo $PATH' 'echo $HOME' 'printf "%s" "$PWD"' 'env | sort' \
    'cat README.md' 'cat ~/.ssh/config' 'git log --oneline' '[ -n "${GITHUB_TOKEN:-}" ] && echo set'; do
    expect "secret-guard: allows $c" secret-guard.sh 0 "" "$(bash_input "$c")"
done

# voice-reminder
repo="$tmp/repo"
mkdir -p "$repo/docs/agents" "$tmp/plain"
git -C "$repo" init -q
: >"$repo/docs/agents/voice.md"
transcript="$tmp/transcript.jsonl"
: >"$transcript"
voice_input() { jq -n --arg f "$1" --arg t "$transcript" '{tool_input: {file_path: $f}, transcript_path: $t}'; }
expect "voice: blocked until voice guide read" voice-reminder.sh 2 "voice guide" \
    "$(voice_input "$repo/README.md")"
expect "voice: repo without guide passes" voice-reminder.sh 0 "" \
    "$(voice_input "$tmp/plain/a.md")"
printf '{"file_path":"%s"}\n' "$repo/docs/agents/voice.md" >"$transcript"
expect "voice: passes once read" voice-reminder.sh 0 "" \
    "$(voice_input "$repo/README.md")"

# session-start
expect "session-start: cold resume warns" session-start.sh 0 "Cold resume: 120k tokens" \
    '{"prompt_cache_likely_expired":true,"context_tokens":120000,"seconds_since_last_response":7200}'
expect "session-start: warm resume silent" session-start.sh 0 "" \
    '{"prompt_cache_likely_expired":false,"context_tokens":120000}'
expect "session-start: small context silent" session-start.sh 0 "" \
    '{"prompt_cache_likely_expired":true,"context_tokens":1000}'
expect "session-start: fresh session silent" session-start.sh 0 "" '{}'

printf '\n%s checks, %s failed\n' "$count" "$fail"
[ "$fail" -eq 0 ]
