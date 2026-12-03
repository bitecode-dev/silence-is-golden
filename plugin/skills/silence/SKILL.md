---
name: silence
description: Use when running, adding or reviewing a command whose output is noise when it works - test suites, linters, formatters in check mode, type checkers, builds, dependency installs, migrations, audits, deploy steps - in a terminal, a justfile, a Makefile, package.json scripts, CI or a utility script; when a command printed hundreds of lines into the context; or when reading the log of a failed step.
---

# silence: one line per step, the rest in a log

**The goal is to save tokens.** Everything a command prints lands in the agent's context and
is paid for on every later turn. A passing step prints one line, a failing one prints one
line and a short tail, and the full output goes to a log nobody opens unless they need
something specific from it.

```text
silence <label> <command> [args...]

ok   ruff (1s)
...  pytest 30s: ........................................................ [ 45%]
FAIL pytest (exit 1, 66s), full output: /…/repo/var/tmp/pytest.log
<the log's last 20 lines>
```

The command keeps your environment, stdin, working directory and exit status; Ctrl-C or a
SIGTERM stops it and everything it started. The log is `<git toplevel>/var/tmp/<label>.log`
(add `var/` to `.gitignore`); the previous run's log stays as `<label>.1.log`.

## What goes through it

- Wrapped: test suites, linters, formatters in check mode, type checkers, builds, installs
  (`uv sync`, `npm ci`, `cargo fetch`), migrations, seeds, audits, coverage, deploy steps,
  and anything else whose output is noise when it works.
- Not wrapped: commands whose output is the answer (`git status`, `ls`, a report, `--version`,
  `just --list`), interactive commands, servers, watchers and log tails.
- Each noisy command of a chain gets its own runner call and label:
  `silence ruff uv run ruff check . && silence pytest uv run pytest -q`.
- An environment assignment goes before the runner (`TZ=UTC silence test npm test`) or
  through `env`: `silence migrate X=1 cmd` looks for a program named `X=1`.
- A long step should print a count the progress line can show: pytest `-q` (`[ 45%]`),
  nextest's `[ 12/340]`, Playwright's `[12/40]`, flutter's `+123 -1`. Keep tools concise
  inside the log too (`pytest -q`, a failures-only reporter): it is what gets read on a failure.

## Reading the logs

- On `ok`: never open the log.
- On `FAIL`: the printed tail is usually enough. Open the log only for something the tail
  lacks, and fetch just that: `grep -n 'FAILED\|Error' var/tmp/pytest.log`, or a `sed -n`
  range around one test. Never read the whole file to survey it.
- Pass the same rules to any subagent you brief.

## In project files

- justfile: one `@` line per step (`@` stops just echoing the command):
  ```just
  quick:
      @silence ruff-format uv run ruff format --check .
      @silence ruff uv run ruff check .
      @silence ty uv run ty check
  test *args:
      @silence pytest uv run pytest -q {{args}}
  ```
- package.json scripts that agents call: `"lint": "silence eslint eslint ."`, and
  `bunfig.toml` `[run] silent = true` so bun does not echo the script.
- A repository that must work without the tool installed vendors the two scripts
  (`scripts/silence` and `scripts/silence.cmd`, from the package's `bin/`) and calls them by path.
- CI: `CI` set makes the runner stream the output as well (the CI log is the only copy).
  `VERBOSE=1` does the same for a human watching.

## Settings

`silence --show-config` prints every setting and where it came from. Files: `~/.config/silence/config.toml`,
then `<repo>/.silence.toml`; then `SILENCE_*` variables; then options. Keys: `log_dir`
(`{top}`, `{project}`, `~`), `tail`, `every`, `progress`, `verbose`, `keep`, `max_age`
(days), `max_size` (`50M`). The hook reads `enforce`, `enforce_extra` and `enforce_except`.

## The hook

This plugin refuses a noisy command that does not go through the runner, and says how to
run it. A command that is genuinely not noise there (a one-off you need to read whole) goes
in `enforce_except` in `.silence.toml`, never around the hook.
