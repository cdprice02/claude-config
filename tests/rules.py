"""Checks settings.json permission rules against command corpora.

The matcher models Claude Code's documented Bash rule semantics (permissions
page: "Wildcard patterns", "Compound commands", "Wrappers"):

- `*` matches any text, including spaces, anywhere in the pattern; a pattern
  with no `*` matches one exact command.
- A trailing ` *` also matches the bare command, but only when it is the
  pattern's only wildcard. The space before the `*` is part of the pattern.
- `:*` is another spelling of a trailing wildcard and is recognised only at
  the very end of a pattern.
- Commands split at `&&`, `||`, `;`, `|`, `|&`, `&` and newlines (outside
  quotes); a deny or ask rule fires when any subcommand matches. `cd` is just
  a subcommand that no rule here matches.
- Before matching, the wrappers `timeout`, `time`, `nice`, `nohup`, `stdbuf`,
  `command`, `builtin` and `noglob` are stripped, as are leading `VAR=value`
  assignments (deny and ask match past any assignment). The raw segment is
  matched too, so a rule written against a wrapper still fires.
- Precedence: deny beats ask beats no rule. Allow rules are not modelled: an
  allow can neither lift a deny nor an ask, and "no rule" means the auto-mode
  classifier decides.

Limits: nested commands (subshells, `$(...)`, `bash -c '...'`), `xargs`,
redirections, the built-in read-only set, and Claude Code's built-in critical
path removal check are not modelled. Wrapper option parsing is approximate
(a duration or numeric argument is skipped). A live session settles the rest;
see docs/smoke-list.md.

Corpora, all under tests/corpus:
- real-commands.txt: commands from real sessions. Each must draw no deny and
  no ask unless expected-outcomes.txt lists it with a reason.
- expected-outcomes.txt: `effect<TAB>command<TAB>reason` rows.
- policy.txt: small hand-written fixtures for the policy edges.
"""

import json
import os
import re
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CORPUS = os.path.join(ROOT, "tests", "corpus")
WRAPPERS = (
    "timeout",
    "time",
    "nice",
    "nohup",
    "stdbuf",
    "command",
    "builtin",
    "noglob",
)
ASSIGN = re.compile(r"""^[A-Za-z_][A-Za-z0-9_]*=("[^"]*"|'[^']*'|\S*)\s+""")


def split_commands(command):
    """Split at unquoted shell separators, keeping each segment's text."""
    segments, cur, quote, i = [], [], None, 0
    while i < len(command):
        c = command[i]
        nxt = command[i + 1] if i + 1 < len(command) else ""
        if quote:
            cur.append(c)
            if c == quote:
                quote = None
        elif c == "\\":
            cur.append(c + nxt)
            i += 1
        elif c in "'\"":
            quote = c
            cur.append(c)
        elif c in ";\n":
            segments.append("".join(cur))
            cur = []
        elif (c == "&" and nxt == "&") or (c == "|" and nxt in "|&"):
            segments.append("".join(cur))
            cur = []
            i += 1
        elif c == "|":
            segments.append("".join(cur))
            cur = []
        elif c == "&" and (not cur or cur[-1] not in "<>") and nxt != ">":
            segments.append("".join(cur))
            cur = []
        else:
            cur.append(c)
        i += 1
    segments.append("".join(cur))
    return [s.strip() for s in segments if s.strip()]


def strip_once(seg):
    m = ASSIGN.match(seg)
    if m:
        return seg[m.end() :].lstrip()
    words = seg.split(None, 1)
    if words and words[0] in WRAPPERS:
        rest = words[1] if len(words) > 1 else ""
        # Skip the wrapper's own options and numeric argument (a duration or
        # niceness); what remains is the real command.
        while True:
            m = re.match(r"(-\S+|\d+[smhd]?)\s+", rest)
            if not m:
                break
            rest = rest[m.end() :]
        return rest
    return None


def variants(seg):
    out = [seg]
    while True:
        nxt = strip_once(out[-1])
        if not nxt or nxt == out[-1]:
            return out
        out.append(nxt)


def pattern_matches(pattern, text):
    if pattern.endswith(":*"):
        pattern = pattern[:-2] + " *"
    if pattern.endswith(" *") and pattern.count("*") == 1 and text == pattern[:-2]:
        return True
    regex = ".*".join(re.escape(part) for part in pattern.split("*"))
    return re.fullmatch(regex, text, re.DOTALL) is not None


def bash_rules(entries):
    return [e[5:-1] for e in entries if e.startswith("Bash(") and e.endswith(")")]


def first_match(rules, command):
    for seg in split_commands(command):
        for text in variants(seg):
            for rule in rules:
                if pattern_matches(rule, text):
                    return rule
    return None


def hook_blocks(command):
    payload = json.dumps({"tool_input": {"command": command}})
    proc = subprocess.run(
        ["bash", os.path.join(ROOT, "scripts", "secret-guard.sh")],
        input=payload,
        capture_output=True,
        text=True,
        check=False,
    )
    return proc.returncode == 2


def read_lines(path):
    with open(path, encoding="utf-8") as fh:
        return [ln.rstrip("\n") for ln in fh if ln.strip() and not ln.startswith("#")]


def load_sections(path):
    sections, name = {}, None
    for line in read_lines(path):
        if line.startswith("[") and line.endswith("]"):
            name = line[1:-1]
            sections[name] = []
        else:
            sections[name].append(line)
    return sections


def lint(perm):
    problems = []
    for kind in ("allow", "ask", "deny"):
        for entry in perm.get(kind, []):
            if not (entry.startswith("Bash(") and entry.endswith(")")):
                continue
            pat = entry[5:-1]
            body = pat[:-2] if pat.endswith(":*") else pat
            if ":*" in body:
                problems.append(
                    f"{kind} {entry}: ':*' is only a wildcard at the very end"
                )
            elif pat.endswith(":*") and "*" in body:
                problems.append(
                    f"{kind} {entry}: ends in ':*' after another '*', so it reads its '*' literally"
                )
    return problems


def verdict(deny, ask, command):
    if first_match(deny, command):
        return "deny"
    if first_match(ask, command):
        return "ask"
    return "none"


def main():
    with open(os.path.join(ROOT, "settings.json"), encoding="utf-8") as fh:
        perm = json.load(fh)["permissions"]
    deny, ask = bash_rules(perm["deny"]), bash_rules(perm["ask"])
    failures, checks = [], 0

    def check(label, ok, detail):
        nonlocal checks
        checks += 1
        if not ok:
            failures.append(f"{label}: {detail}")

    check("lint", not lint(perm), "; ".join(lint(perm)))

    expected = {}
    for row in read_lines(os.path.join(CORPUS, "expected-outcomes.txt")):
        parts = row.split("\t")
        check(
            "expected-outcomes",
            len(parts) == 3 and parts[0] in ("ask", "deny") and parts[2].strip(),
            f"malformed row {row!r}; want effect<TAB>command<TAB>reason",
        )
        if len(parts) == 3:
            expected[parts[1]] = parts[0]

    real = read_lines(os.path.join(CORPUS, "real-commands.txt"))
    for cmd in expected:
        check("expected-outcomes", cmd in real, f"{cmd!r} is not in real-commands.txt")
    for cmd in real:
        got = verdict(deny, ask, cmd)
        want = expected.get(cmd, "none")
        check("real command", got == want, f"{cmd!r} is {got} (want {want})")

    policy = load_sections(os.path.join(CORPUS, "policy.txt"))
    for cmd in policy["not-denied"]:
        rule = first_match(deny, cmd)
        check(
            "must not be denied", rule is None, f"{cmd!r} hits deny rule Bash({rule})"
        )
    for cmd in policy["denied"]:
        check(
            "must be denied",
            first_match(deny, cmd) is not None or hook_blocks(cmd),
            f"{cmd!r} matches no deny rule and the secret guard allows it",
        )
    for cmd in policy["asked"]:
        check(
            "must ask",
            verdict(deny, ask, cmd) == "ask",
            f"{cmd!r} is {verdict(deny, ask, cmd)}",
        )

    for line in failures:
        print("FAIL " + line)
    if failures:
        print(f"rules: {len(failures)} of {checks} checks failed")
        return 1
    print(f"rules ok ({checks} checks, {len(real)} real commands)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
