# Windows

`silence` runs on Windows two ways:

- **from Git Bash, MSYS2 or WSL**, it is the POSIX `bin/silence` script, exactly as on Linux;
- **from cmd.exe or PowerShell**, it is `bin/silence.cmd`, a plain batch file. Batch files
  need no signature and no execution policy applies to them, so it works on a locked-down
  machine where a `.ps1` would be refused.

The uv/pip install puts both scripts in the same folder: cmd.exe and PowerShell find
`silence.cmd` (through `PATHEXT`), Git Bash finds `silence`. The npm install runs a Node
launcher that picks `silence.cmd`, or the sh script when `MSYSTEM` says it was started from
Git Bash or MSYS2; `SILENCE_SHELL=sh` or `SILENCE_SHELL=cmd` forces the choice.

## The same behaviour

Output lines, the log's place and rotation, every setting, its option, variable and
settings-file key, their precedence, `--show-config` and the exit statuses are the same as
the sh runner's ([configuration.md](configuration.md)). The user settings file is
`%USERPROFILE%\.config\silence\config.toml` (or under `%XDG_CONFIG_HOME%`). Logs go to
`{top}\var\tmp\<label>.log` by default; in `log_dir`, `~` is `%USERPROFILE%` and `/` may be
written for `\` (`~/.cache/silence/{project}` is `C:\Users\<you>\.cache\silence\<repository>`).

## What differs, and why

cmd.exe has no background jobs, no `tee` and no regular expressions worth the name, so:

- **The command line is parsed by cmd.exe**, as if you typed it at a prompt: `silence build
  cargo build --release` works as you expect; quote arguments that hold `&`, `|`, `<`, `>` or
  `^` (`silence grep findstr "a|b" file.txt`), and `%NAME%` is expanded when `NAME` is set.
- **Progress lines** come from a second copy of the script that watches the log. The default
  pattern finds a percentage or an `N/M` count; a custom `progress` setting is a `findstr`
  pattern (no `+`, `?` or `|`: `[0-9]*/[0-9]*`), and only that file is read on Windows.
  Escape codes are not stripped from it.
- **Verbose mode** prints the log's new lines once a second instead of streaming bytes.
- **Ctrl-C** goes to every process in the console, the command included, as Windows does;
  cmd.exe then asks whether to stop the batch job.
- **`max_age`** uses `forfiles` (whole days), and **`max_size`** is exact up to 2 GiB.
- Values containing `!` in options or settings files are not supported (delayed expansion).
- A command that keeps running in the background after it returns (a server it started)
  keeps its log open; that is fine, but its output keeps landing in the log.
