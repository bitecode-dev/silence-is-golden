# Agents

The runner saves tokens only if the agent uses it every time. Three layers make sure it does,
in Claude Code, Codex and Gemini CLI alike.

## The Claude Code plugin

```text
/plugin marketplace add bitecode-dev/silence-is-golden
/plugin install silence-is-golden@silence-is-golden
```

or from a terminal:

```sh
claude plugin marketplace add bitecode-dev/silence-is-golden
claude plugin install silence-is-golden@silence-is-golden
```

It holds:

- **`skills/silence`**: when to wrap a command, how to label it, how to wire justfiles and
  package.json scripts, and how to read a log on failure. The agent loads it when it runs
  or writes such commands.
- **a SessionStart hook** printing two lines of context that name the runner, so the agent
  knows before its first command. About 70 tokens per session.
- **a PreToolUse hook on the Bash tool** that refuses a noisy command not run through the
  runner, and answers with the command to run instead:

  ```text
  silence-is-golden: `uv run pytest -x` prints pages when it works. Run it through the quiet
  runner, so only its result line reaches your context:
    silence pytest uv run pytest -x
  ```

The hooks are POSIX sh, so they run wherever Claude Code runs hooks, Windows included (it
runs them with Git Bash there). They do nothing until a runner is there: when neither
`silence` is on the `PATH` nor `scripts/silence` is in the repository, every command is
allowed.

## Codex

Codex reads the same plugin, from the same marketplace:

```sh
codex plugin marketplace add bitecode-dev/silence-is-golden
codex plugin add silence-is-golden@silence-is-golden
```

It gets the same skill and the same two hooks: Codex calls its shell tool `Bash`, passes the
command the same way and blocks on the same answer, and sets `CLAUDE_PLUGIN_ROOT` for plugin
hooks. Codex runs a hook only once you trust it: open `/hooks` in the CLI after installing
(and after each update that changes the hook). Its documentation warns that some tool paths
can skip `PreToolUse`: the skill and the session-start context still apply there.

## Gemini CLI

```sh
gemini extensions install https://github.com/bitecode-dev/silence-is-golden
```

The repository root is also a Gemini CLI extension (`gemini-extension.json`):

- **`GEMINI.md`**, loaded as context in every session: the rules in a few lines, and the
  skill imported after them.
- **a `BeforeTool` hook on `run_shell_command`** (`hooks/hooks.json`) running the same hook
  script: a refused command comes back to the agent with the command to run instead.

On Windows, Codex and Gemini CLI run the hook with `sh`: install Git for Windows and keep its
`usr\bin` (or `bin`) on PATH.

### What the hook refuses

Each command of the line is checked on its own: the line is split on `;`, `&&`, `||`, `|`,
`&` and newlines outside quotes, here-document bodies are skipped, and leading `VAR=value`
assignments and wrappers (`env`, `time`, `nice`, `timeout`, `command`, `exec`, `nohup`,
`bimq run … --`, `bimproc run … --`) are set aside. A command is refused when it starts with:

- Python: `pytest`, `tox`, `nox`, `mypy`, `pyright`, `pylint`, `flake8`, `pydoclint`,
  `coverage run`, `ruff check|format`, `ty check`, `black`, `isort` (also as `python -m …`
  or `uv run …`), `uv sync|lock|build|pip install|pip sync`, `pip install`,
  `manage.py test|migrate|collectstatic`;
- JavaScript: `npm|pnpm|yarn|bun install|i|ci|add|test|t`,
  `npm|pnpm|yarn|bun run build|test|lint|check|typecheck|type-check|e2e`, `tsc`, `vitest`,
  `jest`, `eslint`, `oxlint`, `vue-tsc`, `knip`, `stryker`, `playwright test`,
  `prettier --check`, `oxfmt --check` (also through `npx`, `bunx`, `pnpm exec`, `yarn`);
- Rust and Go: `cargo build|test|check|clippy|nextest|doc|bench|install|deny|update|fetch`
  (and `b`, `t`, `c`), `go build|test|vet|install|generate|mod download`;
- Dart and Flutter: `flutter|dart test|build|analyze|pub get|pub upgrade`;
- others: `make`, `ninja`, `cmake --build`, `meson compile`, `gradle`, `./gradlew`, `mvn`,
  `./mvnw`, `bazel build|test`, `dotnet build|test|restore`, `docker|podman build|pull|compose build`.

Allowed: anything run through `silence` (or a `quiet.sh` script, the runner's predecessor),
any command holding `--version`, `--help`, `-V` or `-h`, and everything not listed: `git`,
`ls`, `grep`, `just` recipes (they wrap their own steps), `sh -c '…'` (its inside is not
inspected).

### Tuning it

In `~/.config/silence/config.toml` or a repository's `.silence.toml`:

```toml
enforce = false                            # turn the hook off here
enforce_extra = '^(terraform plan|ansible-playbook)( |$)'   # refuse these too
enforce_except = '^pytest tests/test_one\.py'               # let these through
```

Both patterns are extended regular expressions, matched against each command after its
prefixes are removed and its spaces squeezed. `SILENCE_ENFORCE=0` in the environment turns
the hook off for a session.

## Any other agent: the AGENTS.md snippet

Agents without hooks still follow written rules most of the time. Paste this into your
`AGENTS.md` (or `CLAUDE.md`, `.cursorrules`, `GEMINI.md`…):

```markdown
## Quiet output

The goal is to spend no token the task does not require. Run every command whose output is
noise when it works (test suites, linters, formatters in check mode, type checkers, builds,
installs, migrations, audits, deploy steps) through the runner:
`silence <label> <command> [args...]`. It prints `ok <label> (Ns)` on success, the log's
path and last lines on failure, and a progress line every 30 s; the full output is in
`var/tmp/<label>.log`.

- Variables go before the runner (`TZ=UTC silence test npm test`); each noisy command of a
  chain gets its own runner call.
- Not wrapped: commands whose output is the answer (`git status`, a listing, `--version`),
  interactive commands, servers and watchers.
- On `ok`, never open the log. On `FAIL`, the printed tail is usually enough; otherwise fetch
  only what you need (`grep -n 'FAILED\|Error' var/tmp/pytest.log`, a line range), never the
  whole file. Pass these rules to every subagent you brief.
```
