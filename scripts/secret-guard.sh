#!/usr/bin/env bash
# PreToolUse (Bash): block commands that would print a secret into the
# transcript. This is a tripwire for honest mistakes, not a boundary: it reads
# command text only, so indirection it cannot see (a name built at runtime, a
# script that prints the secret) passes. Sandboxing is the real boundary.
# Exit 2 blocks the call and tells Claude why.
#
# The analysis is a small shell lexer, so quoting is respected: a name inside
# single quotes or after a backslash is text, and `;`, `|` or `&&` inside a
# quoted message do not split a command. Nested command substitutions,
# `bash -c` payloads, `eval`, env-assignment prefixes and `x=$TOKEN` taint are
# followed.
set -u

warn() {
    echo "secret-guard: $1; commands are not being checked for printed secrets" >&2
    printf '{"systemMessage":"secret-guard: %s; commands are not being checked for printed secrets"}\n' "$1"
    exit 0
}

command -v jq >/dev/null 2>&1 || warn "jq not found on PATH"
command -v python3 >/dev/null 2>&1 || warn "python3 not found on PATH"

cmd=$(jq -r '.tool_input.command // empty')
[ -n "$cmd" ] || exit 0

py=$(
    cat <<'PY'
import os
import re
import sys

# A variable name is secret-looking when its last underscore-separated word is
# one of these: GITHUB_TOKEN, AWS_SECRET_ACCESS_KEY, DB_PASSWORD, but not
# TOKEN_COUNT, SSH_KEY_PATH, NOTOKEN or keyboard.
SECRET_LAST = {"TOKEN", "SECRET", "KEY", "PASSWORD", "PASSWD", "PASS", "PAT",
               "APIKEY", "CREDENTIAL", "CREDENTIALS"}
RESERVED = {"if", "then", "elif", "else", "do", "while", "until", "!", "{", "}",
            "time", "coproc"}
SHELLS = {"bash", "sh", "zsh", "dash", "ksh"}
WRAPPERS = {"command", "builtin", "exec", "nohup", "nice", "time", "sudo",
            "timeout", "xargs", "env", "stdbuf", "setsid"}
DECL = {"export", "declare", "local", "readonly", "typeset"}
FILTERS = {"grep", "egrep", "fgrep", "rg", "ag", "awk", "gawk", "sed"}
ENV_DUMPERS = {"env", "set", "export", "declare", "typeset"}
READERS = {"cat", "bat", "less", "more", "head", "tail", "tac", "nl", "od", "xxd",
           "strings", "base64", "cp", "mv", "grep", "egrep", "fgrep", "rg", "sort",
           "jq", "yq", "cut", "sed", "awk", "gawk", "python", "python3", "perl",
           "ruby", "node", "source", ".", "rev", "paste", "column", "uniq", "fold",
           "diff", "comm", "expand", "unexpand", "tee", "curl", "wget", "split",
           "join", "hexdump", "openssl"}
ASSIGN = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*\+?=")
REDIR = re.compile(r"^(\d*|&)[<>]")
BARE_REDIR = re.compile(r"^(\d*|&)(<<<|<<-|<<|<|>>|>\||>|&>>|&>)$")
VAR = re.compile(r"\$\{?(!?)([A-Za-z_][A-Za-z0-9_]*)")
ENV_SECRET = re.compile(r"token|secret|key|pass|cred|auth|\bpat\b", re.I)

SSH_OK = {"known_hosts", "known_hosts.old", "authorized_keys", "config", ""}
PEM_OK = re.compile(r"(ca-bundle|ca-cert|cacert|public|fullchain|\.pub\.)", re.I)


def block(why):
    sys.stderr.write(
        "Blocked: %s. Do not print secrets; test that a variable is set with "
        '[ -n "${NAME:-}" ] instead.\n' % why)
    sys.exit(2)


def secret_name(name):
    return name.upper().split("_")[-1] in SECRET_LAST


def match_paren(text, k):
    depth, i, n = 0, k, len(text)
    while i < n:
        c = text[i]
        if c == "\\":
            i += 2
            continue
        if c == "'":
            j = text.find("'", i + 1)
            i = n if j < 0 else j + 1
            continue
        if c == '"':
            i += 1
            while i < n and text[i] != '"':
                i += 2 if text[i] == "\\" else 1
            i += 1
            continue
        if c == "(":
            depth += 1
        elif c == ")":
            depth -= 1
            if depth == 0:
                return i
        i += 1
    return n - 1


def parse(text):
    """Split into segments of (separator, words, heredocs); words are (raw, val).

    raw is the word with quotes removed. val is the same with every literal
    dollar (single-quoted or escaped) replaced by NUL, and each command
    substitution by SOH, so a variable reference in val is a live expansion.
    """
    segs, inner = [], []
    words, bodies, docs = [], [], []
    raw, val = [], []
    state = {"inword": False, "quoted": False, "sep": ""}
    i, n = 0, len(text)

    def end_word():
        if state["inword"]:
            r = "".join(raw)
            if words and words[-1][0] in ("<<", "<<-"):
                docs.append((r, state["quoted"]))
            elif r.startswith("<<") and not r.startswith("<<<") and r.lstrip("<-"):
                docs.append((r.lstrip("<-"), state["quoted"]))
            words.append((r, "".join(val)))
        del raw[:], val[:]
        state["inword"] = state["quoted"] = False

    def end_seg(newsep):
        end_word()
        if words:
            segs.append((state["sep"], list(words), list(bodies)))
        del words[:], bodies[:]
        state["sep"] = newsep

    def substitution(start, open_len):
        if open_len == 2:
            j = match_paren(text, start + 1)
        else:
            j = text.find("`", start + 1)
            j = n - 1 if j < 0 else j
        inner.append(text[start + open_len:j])
        raw.append(text[start:j + 1])
        val.append("\x01")
        state["inword"] = True
        return j + 1

    while i < n:
        c = text[i]
        if c == "'":
            j = text.find("'", i + 1)
            j = n if j < 0 else j
            lit = text[i + 1:j]
            raw.append(lit)
            val.append(lit.replace("$", "\x00"))
            state["inword"] = state["quoted"] = True
            i = j + 1
        elif c == '"':
            state["inword"] = state["quoted"] = True
            i += 1
            while i < n and text[i] != '"':
                ch = text[i]
                if ch == "\\" and i + 1 < n and text[i + 1] in '$`"\\':
                    raw.append(text[i + 1])
                    val.append("\x00" if text[i + 1] == "$" else text[i + 1])
                    i += 2
                elif ch == "$" and text[i + 1:i + 2] == "(":
                    i = substitution(i, 2)
                elif ch == "`":
                    i = substitution(i, 1)
                else:
                    raw.append(ch)
                    val.append(ch)
                    i += 1
            i += 1
        elif c == "\\":
            if text[i + 1:i + 2] == "\n":
                i += 2
            elif i + 1 < n:
                raw.append(text[i + 1])
                val.append("\x00" if text[i + 1] == "$" else text[i + 1])
                state["inword"] = True
                i += 2
            else:
                i += 1
        elif c == "$" and text[i + 1:i + 2] == "(":
            i = substitution(i, 2)
        elif c == "`":
            i = substitution(i, 1)
        elif c in " \t":
            end_word()
            i += 1
        elif c == "#" and not state["inword"]:
            while i < n and text[i] != "\n":
                i += 1
        elif c == "\n":
            end_word()
            i += 1
            while docs:
                delim, quoted = docs.pop(0)
                lines = []
                while i < n:
                    j = text.find("\n", i)
                    j = n if j < 0 else j
                    line = text[i:j]
                    i = j + 1
                    if line.strip("\t") == delim:
                        break
                    lines.append(line)
                bodies.append(("\n".join(lines), quoted))
            end_seg("\n")
        elif c in ";()":
            end_seg(c)
            i += 1
        elif c == "|":
            two = text[i:i + 2]
            end_seg("|")
            i += 2 if two in ("||", "|&") else 1
        elif c == "&":
            if text[i - 1:i] in ("<", ">") or (text[i + 1:i + 2] == ">" and not state["inword"]):
                raw.append(c)
                val.append(c)
                state["inword"] = True
                i += 1
            else:
                end_seg("&")
                i += 2 if text[i + 1:i + 2] == "&" else 1
        else:
            raw.append(c)
            val.append(c)
            state["inword"] = True
            i += 1
    end_seg("")
    return segs, inner


def effective(words):
    """Return (assignments, command name, argument words) after prefixes."""
    assigns, k = [], 0
    while True:
        while k < len(words):
            r, v = words[k]
            if r in RESERVED:
                k += 1
            elif ASSIGN.match(v):
                assigns.append(v)
                k += 1
            elif REDIR.match(r):
                k += 2 if BARE_REDIR.match(r) else 1
            else:
                break
        if k >= len(words):
            return assigns, None, []
        name = os.path.basename(words[k][0])
        if name not in WRAPPERS:
            return assigns, name, words[k + 1:]
        j = k + 1
        while j < len(words) and (words[j][0].startswith("-") or ASSIGN.match(words[j][1])):
            j += 1
        if name == "timeout" and j < len(words):
            j += 1
        if j >= len(words):
            return assigns, name, words[k + 1:]
        k = j


def refs_hit(val, tainted):
    for bang, name in VAR.findall(val):
        if bang:
            return "indirect expansion ${!%s}" % name
        if secret_name(name) or name in tainted:
            return "$%s" % name
    return None


def taint(assign, tainted):
    name, value = assign.split("=", 1)
    name = name.rstrip("+")
    if refs_hit(value, tainted):
        tainted.add(name)
    else:
        tainted.discard(name)


def cred_path(tok):
    t = tok.rstrip(")],;")
    m = re.search(r"(?:^|/)\.ssh/(.*)$", t)
    if m:
        base = m.group(1)
        return not (base in SSH_OK or base.endswith(".pub") or base.startswith("config.d/"))
    if re.search(r"(?:^|/)\.aws/(credentials|sso/|cli/cache/)", t):
        return True
    if re.search(r"(?:^|/)\.config/gh/hosts\.yml$", t):
        return True
    if re.search(r"(?:^|/)sops/age/keys\.txt$", t):
        return True
    m = re.search(r"(?:^|/)\.gnupg/(.*)$", t)
    if m:
        return not (m.group(1) == "" or m.group(1).endswith((".conf", ".pub")))
    if re.search(r"(?:^|/)\.netrc$", t):
        return True
    if t.endswith(".pem"):
        return not PEM_OK.search(os.path.basename(t))
    return False


def analyze(text, tainted, depth=0):
    if depth > 6:
        return
    segs, inner = parse(text)
    for sub in inner:
        analyze(sub, tainted, depth + 1)
    prev = None
    for sep, words, bodies in segs:
        assigns, cmd, args = effective(words)
        for a in assigns:
            taint(a, tainted)
        if cmd is None:
            prev = None
            continue
        raws = [r for r, _ in args]
        vals = " ".join(v for _, v in args)

        if cmd == "printenv":
            block("printenv prints the environment")
        if cmd in DECL:
            for _, v in args:
                if ASSIGN.match(v):
                    taint(v, tainted)
        if cmd in SHELLS:
            for idx, r in enumerate(raws):
                if r.startswith("-") and not r.startswith("--") and "c" in r and idx + 1 < len(raws):
                    analyze(raws[idx + 1], tainted, depth + 1)
                    break
        if cmd == "eval":
            analyze(" ".join(raws), tainted, depth + 1)

        if (sep == "|" and prev and cmd in FILTERS and prev[0] in ENV_DUMPERS
                and (prev[0] in ("env", "set") or "-p" in prev[1] or "-x" in prev[1])
                and ENV_SECRET.search(" ".join(raws))):
            block("environment filtered for secrets")

        if cmd in ("echo", "printf", "print") or (cmd == "cat" and "<<<" in raws):
            hit = refs_hit(vals, tainted)
            if hit:
                block("%s is printed" % hit)
        if cmd == "cat":
            for body, quoted in bodies:
                hit = None if quoted else refs_hit(body, tainted)
                if hit:
                    block("%s is printed" % hit)

        if cmd in READERS:
            for r in raws:
                for tok in [r] + [t for t in re.split(r"[\s'\"=:,()<>]+", r) if t]:
                    if cred_path(tok):
                        block("%s reads a credential file" % cmd)
        prev = (cmd, raws)


analyze(sys.stdin.read(), set())
PY
)

printf '%s' "$cmd" | python3 -I -c "$py"
