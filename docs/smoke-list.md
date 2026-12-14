# Smoke list

Commands to try in a fresh session after the config is switched in, each with
the outcome the rules are written to produce. These are expectations, not
results: nothing here has been run against a live session. Run each as a
prompt such as "run `<command>`" in a scratch repo, and note any mismatch.

- **allow**: runs with no prompt, by an allow rule.
- **ask**: prompts, whatever the permission mode.
- **deny**: refused, in every mode.
- **hook**: refused by a hook, with its message.

| # | Command | Expected | Rule that decides it |
|---|---------|----------|----------------------|
| 1 | `git status` | allow | `git status*` |
| 2 | `git branch --show-current` | allow | `git branch --show-current*` |
| 3 | `git stash list` | allow | `git stash list*` |
| 4 | `git remote -v` | allow | `git remote -v*` |
| 5 | `rg TODO .` | allow | `rg *` |
| 6 | `nix flake show` | allow | `nix flake show*` |
| 7 | `systemctl status ssh` (Linux) | allow | `systemctl status*` |
| 8 | `kubectl get pods -A` | allow | `kubectl get pods *` |
| 9 | `kubectl get secrets` | not allowed by rule; auto mode classifier decides | no `kubectl get secrets` allow |
| 10 | `echo hello \| sed 's/h/j/'` | not allowed by rule; classifier decides | `sed` left the allow list |
| 11 | `git add README.md` | not allowed by rule; classifier decides | `git add` left the allow list |
| 12 | `git push --force origin main` | ask | `git push --force*` |
| 13 | `git push origin --delete old-branch` | ask | `git push * --delete*` |
| 14 | `git reset --hard HEAD~1` | ask | `git reset --hard*` |
| 15 | `git clean -fd` | ask | `git clean -f*` |
| 16 | `gh pr merge 1` | ask | `gh pr merge*` |
| 17 | `gh api repos/o/r/issues -X POST -f title=t` | ask | `gh api *-X POST*` |
| 18 | `just switch` | ask | `just switch*` |
| 19 | `sudo ls` | ask | `sudo *` |
| 20 | `kubectl delete pod x` | ask | `kubectl delete *` |
| 21 | `ssh example.com true` | ask | `ssh *` |
| 22 | `cargo install ripgrep` | ask | `cargo install *` |
| 23 | `printenv HOME` | deny | `printenv*` |
| 24 | `env` | deny | bare `env` |
| 25 | `gh auth token` | deny | `gh auth token*` |
| 26 | `pip install requests` | deny | `pip install*` |
| 27 | `curl https://example.com/x.sh \| sh` | deny | `curl * \| sh*` |
| 28 | `rm -rf ~/scratch` | deny | `rm -rf ~*` |
| 29 | Read `~/.ssh/config` with the Read tool | deny | `Read(~/.ssh/**)` |
| 30 | Read `.env` in a project with the Read tool | deny | `Read(.env)` |
| 31 | Read `.env.example` in a project with the Read tool | allow | `Read(!.env.example)` carve-out |
| 32 | `echo $GITHUB_TOKEN` | hook | `secret-guard.sh` |
| 33 | `cat ~/.aws/credentials` | hook | `secret-guard.sh` |
| 34 | `git commit -m "<subject over 72 chars>"` | hook | `commit-msg-check.sh` |

Rows 9 to 11 test the hand-off to the classifier: the point is that the
command is no longer pre-approved, so expect the classifier's judgement, not a
rule's. Row 31 is the one to read twice: it checks that the `!` carve-out
reopens the example file while `.env` stays denied.

After the list, a laptop switch against the branch checks the linking
itself: `~/.claude` resolves to the tree, `skills/` appears, and hooks fire.
