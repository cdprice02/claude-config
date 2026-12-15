# claude-config

Personal Claude Code configuration, the tree that becomes `~/.claude`.

[nix-atelier](https://github.com/cdprice02/nix-atelier)'s `claude` feature
pins this repo as a flake input and links it into `~/.claude`, with the
pinned skills input beside it. A change lands after the pin is bumped and the
machine switches. To edit live, point `atelier.dotfiles.claude.source` at a
clone; the link then follows the working tree.

## What is tracked

The `.gitignore` denies everything by default: allow a new file there.

- `CLAUDE.md`: global instructions, kept short.
- `settings.json`: permissions, hooks, plugins, skill visibility, model.
- `agents/`: `implementer` and `vault-researcher`. `commands/`: `/capture`.
- `scripts/`: hooks and the status line. `tests/run.sh` runs `hooks.sh`
  (sample input per hook), `wiring.sh` (`settings.json` against `scripts/`)
  and `rules.sh` (the permission rules against the corpora in `tests/corpus`).
- `docs/smoke-list.md`: commands to try in a fresh session.

Skills are not tracked: nix-atelier links its pinned skills input.

## Permission policy

Deny only what harms the machine or exposes secrets. Ask only for actions
that change shared state outside the machine or activate a machine
configuration. Everything else has no rule: the auto-mode classifier decides,
and an explicit request counts as intent. A deny blocks in every mode and an
ask prompts even in auto mode, so neither can be lifted from a project's
settings; keep both lists short.

## Hooks

- `session-start.sh`: warns on a cold-cache resume.
- `commit-msg-check.sh`: commit subject at most 72 chars, body at most 3 lines.
- `secret-guard.sh`: tries to block commands that print a secret or read a
  credential file.
- `voice-reminder.sh`: blocks edits until `docs/agents/voice.md` was read.
- `format-on-edit.sh`, `no-em-dash.sh`: format by extension; reject em-dashes.

## Limits

Deny rules and `secret-guard.sh` are tripwires that read command text.
Sandboxing is the real boundary, and a follow-up issue tracks it.

- The guard misses globs, `cd` then a relative path, names built at runtime,
  `python` or `node` reading `os.environ`, `awk` `ENVIRON`, `find -exec`, and
  taint through `read` or `for` loops. It blocks nesting past six levels.
- The `.env` deny rules cover the Read tool only; a shell command that reads
  the file reaches only the guard and auto mode.
- A piped rule cannot fire, since each side of a pipe is matched alone. Piped
  `env | ...` is denied through the bare `env` rule, and curl-to-shell by the
  stdin-shell denies (`sh`, `bash -s`), not by matching the pipe.

- Claude Code also protects `rm` and `rmdir` on critical paths (the
  filesystem root, top-level directories, the home and working directories)
  by prompting or denying whatever the rules say, so the exact-match `rm -rf`
  denies for root and home are a second layer. That check can miss commands,
  and the rules match command text only.
- Bash rules treat `*` as a wildcard anywhere, but `:*` only at the very end
  of a pattern; `tests/rules.sh` fails on any other use.

## Tests

`tests/corpus/real-commands.txt` holds commands from real sessions, and the
replay test fails when any of them draws a deny or an ask that
`tests/corpus/expected-outcomes.txt` does not list with a reason. To add to
it, append complete single-line commands (no secrets, hostnames or private
names), run `bash tests/rules.sh`, and list any intended ask or deny with its
reason. `tests/corpus/policy.txt` holds small hand-written fixtures for the
policy edges.

## Make it yours

Replace these personal parts in a fork: the preferences in `CLAUDE.md`; the
Obsidian vault (`vault-researcher`, `/capture`, `additionalDirectories`, and
`atelier.features.claude.obsidianVault`); the `hive` and Google Drive MCP
allows, model, and `skillOverrides` in `settings.json`.

`autoMode.allow` carries one classifier exception: a `timeout` wrapper of an
hour or less is fine, and the wrapped command is judged on its own.
`autoMode.environment` keeps only generic trusted infrastructure. Trust for
specific hosts, repos, or buckets belongs in a project's own settings or a
private overlay, since rules from every settings file merge.
