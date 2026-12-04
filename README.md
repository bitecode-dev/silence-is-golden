<p align="center"><img src="https://raw.githubusercontent.com/bitecode-dev/silence-is-golden/main/assets/icon.svg" width="128" height="128" alt="A terminal prompt whose underscore is a closed zipper, on a gold tile"></p>

<h1 align="center">Silence is golden</h1>

<p align="center"><strong>Save money when using agents by turning noisy commands into one line output + a log.</strong></p>

---

A coding agent pays for every line a command prints: the line goes into its context and
is paid for again on every later turn. A test suite that passes prints hundreds of dots, a
build thousands of lines, an install a progress bar per package, and none of it is worth a
token.

`silence` runs one command with its output in a log file and prints one line instead:

```text
$ silence pytest uv run pytest -q
ok   pytest (41s)
```

When it fails, you get the log's path and its last lines, which are usually all you need:

```text
$ silence pytest uv run pytest -q
...  pytest 30s: ........................................F............... [ 45%]
FAIL pytest (exit 1, 66s), full output: /home/me/app/var/tmp/pytest.log
FAILED tests/test_billing.py::test_refund_rounds_down - assert 9.99 == 10.0
1 failed, 412 passed in 65.80s
```

While a long step runs, one progress line every 30 seconds shows it is alive and how far it
is (the log's latest percentage or `N/M` count), so a stuck run doesn't look like a quiet one.

Everything else is passed through untouched: the command's environment, stdin, arguments,
working directory and exit status are yours, and Ctrl-C or a SIGTERM stops the command and
everything it started.

## Measured

Fresh agents (Claude Code, claude-opus-5-5, no memory or settings) built ripgrep 16.0.0 and
ran its test suite in a fresh Linux container, five sessions without silence and five with
it (2026-12-04, Claude Code 2.1.336):

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/bitecode-dev/silence-is-golden/main/assets/benchmark-tokens-dark.svg">
  <img src="https://raw.githubusercontent.com/bitecode-dev/silence-is-golden/main/assets/benchmark-tokens-light.svg" alt="Tokens the agent consumed: 108k and $0.130 without silence, 59k and $0.082 with it, means of 5 sessions each (minus 46 % tokens, minus 37 % cost)">
</picture>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/bitecode-dev/silence-is-golden/main/assets/benchmark-time-dark.svg">
  <img src="https://raw.githubusercontent.com/bitecode-dev/silence-is-golden/main/assets/benchmark-time-light.svg" alt="Time the agent took: 1 min 42 s and 5.2 turns without silence, 1 min 13 s and 3.0 turns with it, means of 5 sessions each (minus 29 %)">
</picture>

Without silence, every agent trimmed the output itself (`| tail`, a log and a `grep`), still
let 4,500 characters of compiler and test output into its context, and spent turns reading
it; three of the five also ran the suite a second time with another feature set. With
silence, each one ran two commands, read two `ok` lines (100 characters) and was done in
three turns. Method, transcripts and how to rerun it:
[benchmark/ripgrep](https://github.com/bitecode-dev/silence-is-golden/blob/main/benchmark/ripgrep/README.md).

## Install

The quickest way: give your coding agent this prompt.

```text
Install silence-is-golden (https://github.com/bitecode-dev/silence-is-golden) and make it the
way you run noisy commands here. Read its README, then:
1. Install the `silence` runner with the README's curl line (macOS, Linux, WSL) or its
   PowerShell line (Windows), unless uv or npm is the way this machine installs tools. Check
   that `silence --version` works in a new shell.
2. Install the agent plugin with the README's lines for the agent you are: Claude Code, Codex
   or Gemini CLI, and tell me to restart the session. Any other agent: add the snippet from
   its docs/agents.md to this project's AGENTS.md.
3. From now on, run tests, linters, type checkers, builds and installs as
   `silence <label> <command...>`, and on a failure read only what the printed tail lacks.
```

Or by hand. First the runner, which needs neither Python nor Node:

```sh
curl -fsSL https://raw.githubusercontent.com/bitecode-dev/silence-is-golden/main/install.sh | sh
```

On Windows, in PowerShell:

```powershell
irm https://raw.githubusercontent.com/bitecode-dev/silence-is-golden/main/install.ps1 | iex
```

Then the plugin for your agent, and restart its session:

```sh
# Claude Code (inside a session: /plugin marketplace add …, /plugin install …)
claude plugin marketplace add bitecode-dev/silence-is-golden
claude plugin install silence-is-golden@silence-is-golden
# Codex (then trust the plugin's hooks once in /hooks)
codex plugin marketplace add bitecode-dev/silence-is-golden
codex plugin add silence-is-golden@silence-is-golden
# Gemini CLI
gemini extensions install https://github.com/bitecode-dev/silence-is-golden
```

The installers put the released runner in `~/.local/bin` (`%USERPROFILE%\.local\bin` on
Windows, added to your user PATH, with both `silence.cmd` and the `silence` script that Git
Bash runs); `SILENCE_INSTALL_DIR` changes the folder, `SILENCE_VERSION` the version
([install.sh](https://github.com/bitecode-dev/silence-is-golden/blob/main/install.sh),
[install.ps1](https://github.com/bitecode-dev/silence-is-golden/blob/main/install.ps1)).
The plugins' hook is a POSIX sh script: on Windows it runs under Git Bash's `sh`, which Claude
Code already requires; Codex and Gemini CLI need Git for Windows on PATH. Other agents: paste
the snippet from [docs/agents.md](https://github.com/bitecode-dev/silence-is-golden/blob/main/docs/agents.md)
into your `AGENTS.md`.

If uv or npm is how you install tools, they work too, and update with the rest:

```sh
uv tool install silence-is-golden         # or: pipx install silence-is-golden
npm install -g silence-is-golden-cli      # or: bun add -g silence-is-golden-cli
```

## Use

You don't type these yourself: once installed, your agent wraps its commands in `silence` on
its own (the plugin or the `AGENTS.md` snippet tells it to). This is what it runs, and what
you can run by hand, in a justfile, a Makefile or CI.

```text
silence [options] <label> <command> [args...]
```

The label names the step on the terminal and the log file: `<git toplevel>/var/tmp/<label>.log`
(add `var/` to your `.gitignore`). The previous run's log is kept as `<label>.1.log`.

```sh
silence ruff uv run ruff check .
silence install npm ci
silence build cargo build --release
TZ=UTC silence test npm test          # variables go before the runner
silence -v e2e npx playwright test    # stream the output too, for a human watching
```

In a justfile, one runner call per step, so a gate prints one line per tool:

```just
quick:
    @silence ruff-format uv run ruff format --check .
    @silence ruff uv run ruff check .
    @silence ty uv run ty check
    @silence pytest uv run pytest -q
```

In CI (`CI` set, as GitHub Actions does) the output streams to the job log as well: there it
is the only copy.

## Configure

Every setting has an option, an environment variable and a key in a settings file:

| setting | option | variable | default |
|---|---|---|---|
| where logs go | `--log-dir DIR` | `SILENCE_LOG_DIR` | `{top}/var/tmp` |
| lines printed on failure | `--tail N` | `SILENCE_TAIL` | `20` |
| seconds between progress lines | `--every S` | `SILENCE_EVERY` | `30` (`0`: none) |
| what a progress line looks for | `--progress RE` | `SILENCE_PROGRESS` | a percentage or `N/M` |
| stream the output too | `-v` / `-q` | `SILENCE_VERBOSE` | on when `CI` is set |
| previous logs kept per label | `--keep N` | `SILENCE_KEEP` | `1` |
| delete previous logs older than | `--max-age DAYS` | `SILENCE_MAX_AGE` | `7` |
| drop a previous log bigger than | `--max-size SIZE` | `SILENCE_MAX_SIZE` | `50M` |

```toml
# ~/.config/silence/config.toml (yours), or .silence.toml at the root of a repository
log_dir = "~/.cache/silence/{project}"   # {top}: the git toplevel, {project}: its name
tail = 30
keep = 3
max_age = 14
max_size = "20M"
```

Options win over variables, variables over the repository's file, and that over yours.
`silence --show-config` prints every setting, its value and where it came from. The details,
and what differs on Windows, are in [docs/configuration.md](https://github.com/bitecode-dev/silence-is-golden/blob/main/docs/configuration.md).

## Make your agent use it

Telling an agent once is not enough: it forgets, and it runs `pytest` bare the moment a
test fails. This repository is also a plugin for Claude Code and Codex, and an extension for
Gemini CLI, that makes the runner the only way (installed as shown in [Install](#install)):

- a **hook** refuses a test suite, linter, type checker, build or install that does not go
  through `silence`, and tells the agent the exact command to run instead;
- a **skill** teaches it what to wrap, how to label steps, and how to read a log on failure
  (grep for what the tail lacks, never the whole file);
- a few lines of **context** at session start name the runner, so the hook rarely has to say no.

The three agents share one hook script and one skill. Other agents get the same rules from
the snippet in [docs/agents.md](https://github.com/bitecode-dev/silence-is-golden/blob/main/docs/agents.md),
to paste into your `AGENTS.md`; the page also describes what the hook refuses and how to tune it.

## Documentation

- [docs/configuration.md](https://github.com/bitecode-dev/silence-is-golden/blob/main/docs/configuration.md): settings, files, precedence, log rotation.
- [docs/agents.md](https://github.com/bitecode-dev/silence-is-golden/blob/main/docs/agents.md): the plugin, the hook's rules, the `AGENTS.md` snippet.
- [docs/windows.md](https://github.com/bitecode-dev/silence-is-golden/blob/main/docs/windows.md): the cmd.exe runner and what it does differently.
- `silence --help`.

## Licence

MIT.
