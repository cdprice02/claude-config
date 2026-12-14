# claude-config

Personal Claude Code configuration, the tree that becomes `~/.claude`.

## How it reaches `~/.claude`

[nix-atelier](https://github.com/cdprice02/nix-atelier)'s `claude` feature
pins this repo as a flake input and links it into `~/.claude`, with the
pinned skills input linked beside it. A change lands on a machine after the
pin is bumped and the machine switches. To edit live instead, point
`atelier.dotfiles.claude.source` at a clone of this repo; the link then
follows the working tree with no switch.

## What is tracked

The `.gitignore` denies everything by default, so a new file is ignored until
it is allowed there.

| Path | Purpose |
|---|---|
| `CLAUDE.md` | Global instructions, loaded every session; kept short |
| `settings.json` | Permissions, hooks, plugins, skill visibility, model |
| `agents/` | `implementer` (builds a grilled issue) and `vault-researcher` |
| `commands/` | `/capture`, which captures the conversation into the vault |
| `scripts/` | Hooks and the status line |
| `tests/` | `hooks.sh` feeds each hook sample input; `wiring.sh` checks `settings.json` against `scripts/` |
| `docs/` | `smoke-list.md`, commands to try in a fresh session |

Skills are not tracked here: nix-atelier links its pinned skills input.
Visibility is set in `settings.json` `skillOverrides`.

## Hooks

| Event | Script | What |
|---|---|---|
| SessionStart | `session-start.sh` | Warns on a cold-cache resume |
| PreToolUse (Bash) | `commit-msg-check.sh` | Commit subject at most 72 chars, body at most 3 lines, no em-dashes |
| PreToolUse (Bash) | `secret-guard.sh` | Blocks commands that print a secret or read a credential file |
| PreToolUse (Write/Edit) | `voice-reminder.sh` | In a repo with `docs/agents/voice.md`, blocks edits until it was read |
| PostToolUse (Write/Edit) | `format-on-edit.sh` | `ruff`, `rustfmt`, or `nixfmt` by extension |
| PostToolUse (Write/Edit) | `no-em-dash.sh` | Rejects em-dashes in written text |

`statusline.sh` is the status line. Permission rules are tripwires, not a
boundary: Bash patterns match command text only. Sandboxing is tracked in
issue #2.

## Make it yours

These parts are personal; replace them in a fork:

- `CLAUDE.md`: the writing and verification preferences.
- The Obsidian vault: `OBSIDIAN_VAULT` comes from nix-atelier's
  `atelier.features.claude.obsidianVault`; `vault-researcher`, `/capture`,
  and `additionalDirectories` assume one.
- `settings.json`: the `hive` and Google Drive MCP allows, the model, and the
  `skillOverrides`.

The `.env` rules in `settings.json` cover the Read tool only. A shell
command that reads the file bypasses them; `secret-guard.sh` and auto mode
are the other layers.

## Checks

`tests/hooks.sh` and `tests/wiring.sh` run in CI and pre-commit, beside
`shellcheck`, `markdownlint`, `actionlint`, `gitleaks`, and a schema check of
`settings.json`.
