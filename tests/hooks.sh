#!/usr/bin/env bash
# Feeds each hook a sample tool-call JSON on stdin and checks its exit code and
# message. Run from anywhere: paths resolve from this file. Needs jq and
# python3, like the hooks themselves.
# shellcheck disable=SC2016 # sample commands are deliberately unexpanded
set -u

root=$(cd -- "$(dirname -- "$0")/.." && pwd)
scripts="$root/scripts"
tmp=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$tmp"' EXIT

bash_bin=$(command -v bash)
# A PATH with no jq, for the missing-dependency warnings.
mkdir "$tmp/nojq"
emdash=$(printf '\342\200\224')
fail=0
count=0

# expect NAME SCRIPT EXIT SUBSTRING INPUT
# SUBSTRING must appear in stderr+stdout; empty means no output expected.
expect() {
    name=$1 script=$2 want=$3 needle=$4 input=$5
    count=$((count + 1))
    # shellcheck disable=SC2086 # ENVS is a space-separated list of VAR=value
    out=$(printf '%s' "$input" | env ${ENVS:-} "$bash_bin" "$scripts/$script" 2>&1)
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

# secret-guard: each of these must be blocked
blocks() {
    for c in "$@"; do
        expect "secret-guard: blocks ${c%%$'\n'*}" secret-guard.sh 2 "Blocked" "$(bash_input "$c")"
    done
}
# and each of these must pass
allows() {
    for c in "$@"; do
        expect "secret-guard: allows ${c%%$'\n'*}" secret-guard.sh 0 "" "$(bash_input "$c")"
    done
}
blocks 'echo $GITHUB_TOKEN' 'echo "${AWS_SECRET_ACCESS_KEY}"' 'printf "%s" $API_KEY' \
    'echo $db_password' 'FOO=1 echo $GITHUB_TOKEN' 'A=1 B=2 printf %s $API_KEY' \
    'bash -c "echo $GITHUB_TOKEN"' "sh -c 'echo \$GITHUB_TOKEN'" "bash -lc 'printenv'" \
    "eval 'echo \$GITHUB_TOKEN'" 'if true; then echo $GITHUB_TOKEN; fi' \
    '{ echo $GITHUB_TOKEN; }' 'for i in 1; do printenv; done' \
    'echo $(printenv)' 'echo `printenv GITHUB_TOKEN`' 'echo "$(printenv HOME)"' \
    'echo ${!NAME}' 'NAME=GITHUB_TOKEN; echo ${!NAME}' \
    'x=$GITHUB_TOKEN; echo $x' 'export y=$API_KEY && printf %s "$y"' \
    'printenv' 'printenv HOME' '/usr/bin/printenv' 'command printenv' 'env printenv' \
    'env | grep -i token' 'cd x && env | grep -i secret' 'set | grep -i password' \
    'export -p | grep -i key' 'env | awk "/PAT/"' \
    'cat ~/.aws/credentials' 'cat ~/.ssh/id_ed25519' 'cat ~/.ssh/*' 'cat < ~/.ssh/id_rsa' \
    'head -c 40 ~/.config/gh/hosts.yml' 'cat ~/.config/sops/age/keys.txt' 'cat privkey.pem' \
    'tail ~/.netrc' 'tac ~/.ssh/id_rsa' 'nl ~/.ssh/id_rsa' 'od -c ~/.ssh/id_rsa' 'xxd ~/.ssh/id_rsa' \
    'sort ~/.aws/credentials' 'jq . ~/.aws/credentials' 'yq . ~/.config/gh/hosts.yml' \
    'cut -c1-9 ~/.ssh/id_rsa' 'sed p ~/.ssh/id_rsa' 'awk 1 ~/.ssh/id_rsa' \
    'python3 -c "print(open(\"/home/u/.ssh/id_rsa\").read())"' 'source ~/.aws/credentials' \
    'rev ~/.ssh/id_rsa' 'paste ~/.ssh/id_rsa' 'column ~/.ssh/id_rsa' 'uniq ~/.ssh/id_rsa' \
    'fold ~/.ssh/id_rsa' 'diff ~/.ssh/id_rsa x' 'comm ~/.ssh/id_rsa x' 'expand ~/.ssh/id_rsa' \
    'unexpand ~/.ssh/id_rsa' 'cat ~/.gnupg/private-keys-v1.d/k.key' 'echo ok; cat ~/.ssh/id_rsa'
allows 'echo hello' 'echo $PATH' 'echo $HOME' 'printf "%s" "$PWD"' \
    'cat README.md' 'git log --oneline' '[ -n "${GITHUB_TOKEN:-}" ] && echo set' \
    'echo keyboard passenger monkey' 'echo $KEYBOARD $PASSENGER $MONKEY' 'echo $NOTOKEN' \
    'echo $TOKEN_COUNT' 'echo $SSH_KEY_PATH' 'echo $monkey' \
    "echo '\$GITHUB_TOKEN'" 'echo \$GITHUB_TOKEN' 'echo "\$GITHUB_TOKEN"' \
    "bash -c 'echo hello'" 'echo hi # $GITHUB_TOKEN' 'x=1; echo $x' \
    'echo hello | grep -i token' 'env FOO=1 ls' 'grep -rn printenv docs' \
    'cat ~/.ssh/config' 'cat ~/.ssh/known_hosts' 'cat ~/.ssh/authorized_keys' \
    'cat ~/.ssh/id_ed25519.pub' 'ls ~/.ssh/id_rsa' 'stat ~/.aws/credentials' \
    'cat /etc/ssl/certs/ca-bundle.crt' 'cat /etc/ssl/certs/ca-bundle.pem' 'cat public.pem' 'cat server.crt' \
    'cat a.txt; ls ~/.aws/credentials' 'cat a.txt && stat ~/.ssh/id_rsa' 'cat a.txt | wc -l; ls ~/.ssh/id_rsa' \
    'git commit -m "feat: add thing; printenv"' 'git commit -m "x && cat ~/.ssh/id_rsa | head"' \
    'git commit -m "fix: echo $GITHUB_TOKEN docs"'
heredoc=$'git commit -m "$(cat <<\'EOF\'\nfeat: x\n\nmentions printenv; cat ~/.ssh/id_rsa and $GITHUB_TOKEN\nEOF\n)"'
allows "$heredoc"
blocks $'cat <<EOF\nvalue: $GITHUB_TOKEN\nEOF'
allows $'cat <<\'EOF\'\nvalue: $GITHUB_TOKEN\nEOF'

# writers and transformers are not readers; a credential-looking name is not a read
allows 'cp server.pem /etc/ssl/' 'mv key.pem old.pem' 'curl -o x.pem https://example.com/x' \
    'openssl x509 -in cert.pem -noout -text' 'tee out.pem' 'wget -O a.pem https://example.com/a'
# the pattern argument of grep, rg and sed is not a file
allows 'rg ".ssh/id_rsa" src' 'grep -rn "\.pem" .' "grep -n 'privkey.pem' docs/x.md" \
    'sed -n "/id_rsa.pem/p" notes.txt'
blocks 'grep -rn foo ~/.ssh/id_rsa' 'rg token ~/.aws/credentials' 'grep -e foo ~/.ssh/id_rsa' \
    'grep -n pat < ~/.ssh/id_rsa' 'sed -n 1p ~/.ssh/id_rsa'
# path normalisation and the wider credential list
blocks 'cat ~/.ssh//id_rsa' 'cat ~/./.ssh/id_rsa' 'cat /home/u/.ssh/./id_rsa' \
    'cat ~/.config/gh/hosts.yaml' 'cat ~/.git-credentials' 'cat ~/.npmrc' \
    'cat ~/.docker/config.json' 'cat /etc/shadow' 'cat /proc/self/environ' \
    'strings /proc/1234/environ' 'xargs -0 -n1 < /proc/self/environ' 'tr "\0" "\n" < /proc/self/environ'
allows 'cat /etc/passwd' 'ls /proc/self/status' 'cat /proc/self/status'
# redirects glued to the command name
blocks 'cat</home/u/.ssh/id_rsa' 'head -1</home/u/.ssh/id_rsa' $'cat<<EOF\nvalue: $GITHUB_TOKEN\nEOF' \
    'cat<<<$GITHUB_TOKEN'
allows 'cat</dev/null' 'echo hi>out.txt' 'ls 2>&1' 'ls >/dev/null 2>&1' 'echo a &>/dev/null' \
    $'cat<<\'EOF\'\n$GITHUB_TOKEN\nEOF'
# a heredoc or here-string fed to a shell is a command payload
blocks $'bash <<EOF\necho $GITHUB_TOKEN\nEOF' $'sh <<\'EOF\'\nprintenv\nEOF' \
    $'bash <<-EOF\ncat ~/.ssh/id_rsa\nEOF' 'bash <<< "printenv"' $'zsh<<EOF\nprintenv\nEOF'
allows $'bash <<EOF\necho hello\nEOF' $'bash <<EOF\necho keyboard\nEOF'
# public key names pass; other key names still block
allows 'echo $PUBLIC_KEY' 'echo $SSH_PUBLIC_KEY' 'echo $DEPLOY_PUB_KEY' 'echo $PUB_KEY'
blocks 'echo $PRIVATE_KEY' 'echo $SSH_KEY' 'echo $PUBLIC_KEY_TOKEN'
# nesting: six levels are followed, a seventh is blocked, not passed
nest6='echo $(echo $(echo $(echo $(echo $(echo $(echo hi))))))'
nest7='echo $(echo $(echo $(echo $(echo $(echo $(echo $(echo hi)))))))'
nest7s='echo $(echo $(echo $(echo $(echo $(echo $(echo $(printenv)))))))'
allows "$nest6"
expect "secret-guard: blocks nesting past 6" secret-guard.sh 2 "too deep" "$(bash_input "$nest7")"
expect "secret-guard: blocks secret at depth 7" secret-guard.sh 2 "Blocked" "$(bash_input "$nest7s")"

# missing jq: a visible warning, not a silent pass
ENVS="PATH=$tmp/nojq" expect "secret-guard: warns without jq" secret-guard.sh 0 "jq not found" \
    '{"tool_input":{"command":"printenv"}}'
ENVS="PATH=$tmp/nojq" expect "session-start: warns without jq" session-start.sh 0 "jq not found" '{}'
# jq present but unable to read the input: the same visible warning
expect "secret-guard: warns on bad JSON" secret-guard.sh 0 "could not read" 'not json'
expect "secret-guard: warns on non-string command" secret-guard.sh 0 "could not read" \
    '{"tool_input":{"command":123}}'
expect "secret-guard: warns on lone surrogate" secret-guard.sh 0 "could not read" \
    '{"tool_input":{"command":"\ud800"}}'
expect "secret-guard: no command passes silently" secret-guard.sh 0 "" '{"tool_input":{"file_path":"x"}}'
expect "session-start: warns on bad JSON" session-start.sh 0 "could not read" 'not json'
ENVS="PATH=$tmp/nojq" expect "statusline: warns without jq" statusline.sh 0 "jq not found" '{}'

# format-on-edit
expect "format: unknown extension silent" format-on-edit.sh 0 "" \
    "$(edit_input "$tmp/a.txt" x)"
expect "format: no file path silent" format-on-edit.sh 0 "" '{"tool_input":{}}'
if command -v ruff >/dev/null 2>&1; then
    printf 'x   =  1\n' >"$tmp/a.py"
    expect "format: python file edit passes" format-on-edit.sh 0 "" "$(edit_input "$tmp/a.py" x)"
    count=$((count + 1))
    if [ "$(cat "$tmp/a.py")" = "x = 1" ]; then
        echo "ok   format: ruff rewrote the file"
    else
        fail=$((fail + 1))
        echo "FAIL format: ruff did not rewrite the file"
    fi
else
    echo "skip format: ruff not installed"
fi

# statusline
mkdir -p "$tmp/home/.claude"
printf '{"autoCompactWindow":100000}\n' >"$tmp/home/.claude/settings.json"
ENVS="HOME=$tmp/home" expect "statusline: model and directory" statusline.sh 0 "Zeta" \
    '{"model":{"display_name":"Zeta"},"cwd":"/tmp/projx"}'
ENVS="HOME=$tmp/home" expect "statusline: context bar against the window" statusline.sh 0 "50k/100k" \
    '{"model":{"display_name":"Zeta"},"cwd":"/tmp/projx","context_window":{"current_usage":{"input_tokens":50000}}}'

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
