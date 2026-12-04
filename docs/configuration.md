# Configuration

`silence` reads its settings from five places. Each one overrides the ones before it:

1. the defaults below;
2. your settings file, `~/.config/silence/config.toml` (`$XDG_CONFIG_HOME/silence/config.toml`
   when that variable is set; on Windows `%USERPROFILE%\.config\silence\config.toml`);
3. the repository's settings file, `.silence.toml` at the git toplevel (where `silence` runs
   outside a repository: in the working directory);
4. the file named by `--config FILE` or `SILENCE_CONFIG`, when there is one (it must exist);
5. environment variables;
6. command-line options.

`silence --show-config` prints the files it read, then every setting with its value and the
place it came from:

```text
$ SILENCE_KEEP=3 silence --tail 5 --show-config
silence 0.1.4
settings files, lowest precedence first:
  /home/me/.config/silence/config.toml (none)
  /home/me/app/.silence.toml (read)
log_dir   = {top}/var/tmp   (default)
tail      = 5   (option --tail)
every     = 30   (default)
progress  = [0-9]+ ?%|[0-9]+/[0-9]+   (default)
verbose   = false   (default)
keep      = 3   (env SILENCE_KEEP)
max_age   = 14   (/home/me/app/.silence.toml)
max_size  = 50M   (default)
{top} = /home/me/app
```

## Settings

| key | option | variable | default | what it does |
|---|---|---|---|---|
| `log_dir` | `--log-dir DIR` | `SILENCE_LOG_DIR` | `{top}/var/tmp` | Where logs go. `{top}` is the git toplevel (else the working directory), `{project}` its directory name, a leading `~` your home. A relative path is relative to `{top}`. |
| `tail` | `--tail N` | `SILENCE_TAIL` | `20` | Lines of the log printed after a `FAIL` line. `0` prints none. |
| `every` | `--every SECONDS` | `SILENCE_EVERY` | `30` | Seconds between progress lines while the command runs. `0`: no progress lines. |
| `progress` | `--progress REGEX` | `SILENCE_PROGRESS` | `[0-9]+ ?%\|[0-9]+/[0-9]+` | The progress line is the log's last line matching this extended regular expression, else its last non-empty line. On Windows it is a `findstr` pattern (see [windows.md](windows.md)). |
| `verbose` | `-v`, `--verbose`; `-q`, `--quiet` | `SILENCE_VERBOSE` | `false`, or `true` when `CI` or `VERBOSE` is set | Stream the output to the terminal as well as to the log. No tail is printed on failure then: you saw it. |
| `keep` | `--keep N` | `SILENCE_KEEP` | `1` | How many previous runs' logs to keep per label, as `<label>.1.log` (the last one) to `<label>.N.log`. `0` keeps none. |
| `max_age` | `--max-age DAYS` | `SILENCE_MAX_AGE` | `7` | At each run, previous runs' logs (`*.<n>.log`, any label) older than this many days are deleted. `0`: never. The current `<label>.log` of each label is never deleted. |
| `max_size` | `--max-size SIZE` | `SILENCE_MAX_SIZE` | `50M` | A log bigger than this is not kept as `<label>.1.log`: the next run deletes it instead. `K`, `M` and `G` are powers of 1024; a bare number is bytes; `0` keeps any size. |

Older names still work, so a project moving from a `quiet.sh` script keeps its settings:
`QUIET_LOG_DIR`, `QUIET_TAIL`, `QUIET_EVERY` and `QUIET_PROGRESS` are read when the
`SILENCE_` variable is not set, and `VERBOSE` (any value but `0`, `false`, `no`) turns
streaming on like `CI` does. `SILENCE_VERBOSE`, when set, wins over both.

Options go before the label. `--name=value` works as well as `--name value`, and `--` ends
the options (for a label that starts with a dash).

## The settings file

A flat subset of TOML: one `key = value` per line, `#` comment lines, blank lines. Values may
be bare (`tail = 30`), in double quotes (`"\\"` is a backslash) or in single quotes (taken as
they are, handy for regular expressions). An unknown key is reported on stderr and ignored.

```toml
# .silence.toml, committed with the repository
log_dir = "var/log/steps"
every = 15
progress = '\[ *[0-9]+/[0-9]+\]'     # nextest's [ 12/340]

# read by the agent hook only (docs/agents.md)
enforce_extra = '^terraform (plan|apply)'
```

## Logs and their rotation

Each run writes `<log_dir>/<label>.log` from scratch. Before it starts, the previous logs of
that label move down one step: `<label>.log` becomes `<label>.1.log`, `<label>.1.log`
becomes `<label>.2.log`, up to `keep`; the oldest one beyond `keep` is deleted. A log over
`max_size` is deleted rather than kept. Then every previous run's log in the directory older
than `max_age` days goes, whatever its label.

The label becomes a file name: `/`, `\`, `:`, `*`, `?`, `"`, `<`, `>`, `|` and spaces turn
into `-` (`web/unit tests` logs to `web-unit-tests.log`). Two runs of the same label at the
same time write the same file: give parallel steps their own labels.

A central log directory works too: `log_dir = "~/.cache/silence/{project}"` keeps every
repository's logs out of its tree, one folder per repository name.

On Windows the same settings give the same places, with backslashes: the default is
`{top}\var\tmp`, `~` is `%USERPROFILE%`, and `/` may be written for `\`, so the setting above
logs to `C:\Users\<you>\.cache\silence\<repository>\`.

## Exit statuses

- the command's own status, whatever it is;
- `130`, `143` or `129` when `silence` itself was stopped by SIGINT, SIGTERM or SIGHUP (it stops
  the command and the processes it started first);
- `2`: a usage error (unknown option, a setting that is not a number, no command);
- `125`: `silence` could not create the log directory or write the log.

`127` (command not found) comes from the shell, with its message in the printed tail.
