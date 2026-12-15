#!/usr/bin/env bash
# Permission rules in settings.json against the corpora in tests/corpus; the
# matcher and its documented limits live in rules.py.
set -u
dir=$(cd -- "$(dirname -- "$0")" && pwd)
exec python3 -I "$dir/rules.py"
