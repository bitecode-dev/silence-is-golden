# silence-is-golden

Run tests, linters, type checkers, builds and installs as `silence <label> <command...>`: one
line on success, the log's tail on failure, the full output in `var/tmp/<label>.log`. Never
open a log after "ok"; after "FAIL", read only what the tail lacks (grep, a line range).
Commands whose output is the answer (a listing, `--version`, git) run as they are. A hook
refuses the noisy ones run bare and gives the command to run instead.

The details, shared with the Claude Code and Codex plugin:

@./plugin/skills/silence/SKILL.md
