#!/bin/sh
# SessionStart hook: two lines of context naming the runner, when one is installed (its
# stdout becomes context for the agent). Silent otherwise.
set -u
project_top=$(git rev-parse --show-toplevel 2>/dev/null) || project_top=$(pwd)
if command -v silence >/dev/null 2>&1; then
    runner=silence
elif [ -x "$project_top/scripts/silence" ]; then
    runner=scripts/silence
else
    exit 0
fi
cat <<CONTEXT
silence-is-golden: run tests, linters, type checkers, builds and installs as \`$runner <label> <command...>\`: one line on success, the log's tail on failure, the full output in var/tmp/<label>.log.
Never open a log after "ok"; after "FAIL", read only what the tail lacks (grep, a line range). Commands whose output is the answer (a listing, --version, git) run as they are.
CONTEXT
