import os
import shutil
import subprocess
import sys
from dataclasses import dataclass
from pathlib import Path

import pytest

REPOSITORY_ROOT = Path(__file__).resolve().parent.parent
SH_RUNNER_PATH = REPOSITORY_ROOT / "bin" / "silence"
HOOK_PATH = REPOSITORY_ROOT / "plugin" / "hooks" / "require-silence.sh"


def find_git_for_windows_root() -> Path | None:
    """Return Git for Windows' install folder, the one holding cmd/git.exe, found from `git`.

    Returns:
        The folder, or None when `git` is not Git for Windows' (or not on PATH).
    """
    git_path = shutil.which("git")
    if git_path is None:
        return None
    for folder in Path(git_path).resolve().parents:
        if (folder / "cmd" / "git.exe").exists():
            return folder
    return None


def list_posix_shell_commands() -> list[list[str]]:
    """List the POSIX shells this machine has that the runner promises to work with.

    The system `sh` comes last, unless it is one of the others under another name (Debian's
    is dash): it is what the runner's `#!/bin/sh` gets, such as macOS's bash 3.2. On Windows,
    Git for Windows' sh and bash (Git Bash).

    Returns:
        One command line per shell, to run a script with.
    """
    candidate_shell_commands = (["dash"], ["bash", "--posix"], ["busybox", "sh"], ["zsh", "--emulate", "sh"])
    if sys.platform == "win32":
        # Git for Windows' own sh and bash, by full path: what `#!/bin/sh` gets in Git Bash.
        # Any other `bash` on PATH is WSL's launcher (System32, or an app alias in
        # WindowsApps); Git's bin\bash.exe is a wrapper around usr\bin\bash.exe that hangs on
        # a pipe; its dash is no shell a Windows user runs `silence` with (and hangs there).
        git_for_windows_root = find_git_for_windows_root()
        if git_for_windows_root is None:
            return []
        git_binaries_directory = git_for_windows_root / "usr" / "bin"
        shell_commands = [
            [str(git_binaries_directory / f"{shell_command[0]}.exe"), *shell_command[1:]]
            for shell_command in (["bash", "--posix"], ["sh"])
            if (git_binaries_directory / f"{shell_command[0]}.exe").exists()
        ]
        return shell_commands
    shell_commands = [shell_command for shell_command in candidate_shell_commands if shutil.which(shell_command[0])]
    listed_shell_paths = {Path(shutil.which(shell_command[0]) or "").resolve() for shell_command in shell_commands}
    system_shell_path = shutil.which("sh")
    if system_shell_path and Path(system_shell_path).resolve() not in listed_shell_paths:
        shell_commands.append(["sh"])
    return shell_commands


POSIX_SHELL_COMMANDS = list_posix_shell_commands()


def run_with_lf_stdin(command: list[str], *, stdin_text: str = "", **run_options) -> subprocess.CompletedProcess[str]:
    """Run a command with `stdin_text` as LF bytes, and return its output as LF text.

    Python's text mode would send CRLF on Windows, and a POSIX `read` keeps the CR.

    Args:
        command: The program and its arguments.
        stdin_text: What the command reads on stdin.
        **run_options: More `subprocess.run` options (cwd, env, timeout, check).

    Returns:
        The finished process, its stdout and stderr decoded as UTF-8 with LF line ends.
    """
    completed = subprocess.run(command, input=stdin_text.encode(), capture_output=True, **run_options)
    return subprocess.CompletedProcess(
        completed.args,
        completed.returncode,
        completed.stdout.decode(errors="replace").replace("\r\n", "\n"),
        completed.stderr.decode(errors="replace").replace("\r\n", "\n"),
    )


def with_forward_slashes(text: str) -> str:
    """Return `text` with every backslash a slash, to compare paths the runner prints.

    On Windows the runner joins `/var/tmp/...` to a `C:\\...` base, or prints `C:/...`.

    Args:
        text: Text holding paths.

    Returns:
        The same text with `/` as its only path separator.
    """
    return text.replace("\\", "/")


def read_shell_working_directory(directory: Path) -> str:
    """Return what `pwd` prints in `directory` for the `sh` on PATH (Git Bash: `/c/...`).

    Args:
        directory: The directory to start `sh` in.

    Returns:
        The path as that shell spells it.
    """
    return subprocess.run(["sh", "-c", "pwd"], cwd=directory, capture_output=True, text=True, check=True).stdout.strip()


@dataclass(frozen=True, slots=True)
class RunnerResult:
    exit_status: int
    stdout: str
    stderr: str


@pytest.fixture(autouse=True)
def forget_the_calling_git_repository(monkeypatch: pytest.MonkeyPatch) -> None:
    """Drop the GIT_* variables a git hook exports (GIT_DIR in a worktree's pre-push gate).

    Inherited, they point every `git` the tests and the runner start at this repository
    instead of the test's own, and the runner's logs land in this checkout's var/tmp.
    """
    for variable_name in [name for name in os.environ if name.startswith("GIT_")]:
        monkeypatch.delenv(variable_name)


@pytest.fixture
def project_directory(tmp_path: Path) -> Path:
    """A git repository with no settings, the runner's {top}."""
    subprocess.run(["git", "init", "-q", str(tmp_path)], check=True)
    return tmp_path


@pytest.fixture
def clean_environment(tmp_path: Path) -> dict[str, str]:
    """The environment without the runner's variables, and an empty user config dir."""
    environment = {
        name: value
        for name, value in os.environ.items()
        if not name.startswith(("SILENCE_", "QUIET_")) and name not in {"VERBOSE", "CI"}
    }
    environment["XDG_CONFIG_HOME"] = str(tmp_path / "xdg-config")
    return environment


@pytest.fixture(params=POSIX_SHELL_COMMANDS, ids=lambda shell_command: Path(shell_command[0]).stem)
def run_silence(request: pytest.FixtureRequest, project_directory: Path, clean_environment: dict[str, str]):
    shell_command: list[str] = request.param

    def run(*arguments: str, extra_environment: dict[str, str] | None = None, stdin_text: str = "") -> RunnerResult:
        completed = run_with_lf_stdin(
            [*shell_command, str(SH_RUNNER_PATH), *arguments],
            stdin_text=stdin_text,
            cwd=project_directory,
            env={**clean_environment, **(extra_environment or {})},
            timeout=60,
        )
        return RunnerResult(completed.returncode, completed.stdout, completed.stderr)

    return run
