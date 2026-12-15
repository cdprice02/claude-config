#!/usr/bin/env bash
# The one entry point for CI and pre-commit: run every check, fail if any did.
set -u

dir=$(cd -- "$(dirname -- "$0")" && pwd)
status=0

for t in hooks.sh wiring.sh rules.sh; do
    bash "$dir/$t" || status=1
done

exit "$status"
