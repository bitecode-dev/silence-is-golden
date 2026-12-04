import os
import shutil
import subprocess
from dataclasses import dataclass
from pathlib import Path

import pytest

REPOSITORY_ROOT = Path(__file__).resolve().parent.parent
SH_RUNNER_PATH = REPOSITORY_ROOT / "bin" / "silence"
HOOK_PATH = REPOSITORY_ROOT / "plugin" / "hooks" / "require-silence.sh"


def list_posix_shell_commands() -> list[list[str]]:
    """List the POSIX shells this machine has that the runner promises to work with.

    The system `sh` comes last, unless it is one of the others under another name (Debian's
    is dash): it is what the runner's `#!/bin/sh` gets, such as macOS's bash 3.2.

    Returns:
        One command line per shell, to run a script with.
    """
    shell_commands = [
        shell_command
        for shell_command in (["dash"], ["bash", "--posix"], ["busybox", "sh"], ["zsh", "--emulate", "sh"])
        if shutil.which(shell_command[0])
    ]
    listed_shell_paths = {Path(shutil.which(shell_command[0]) or "").resolve() for shell_command in shell_commands}
    system_shell_path = shutil.which("sh")
    if system_shell_path and Path(system_shell_path).resolve() not in listed_shell_paths:
        shell_commands.append(["sh"])
    return shell_commands


POSIX_SHELL_COMMANDS = list_posix_shell_commands()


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


@pytest.fixture(params=POSIX_SHELL_COMMANDS, ids=lambda shell_command: shell_command[0])
def run_silence(request: pytest.FixtureRequest, project_directory: Path, clean_environment: dict[str, str]):
    shell_command: list[str] = request.param

    def run(*arguments: str, extra_environment: dict[str, str] | None = None, stdin_text: str = "") -> RunnerResult:
        completed = subprocess.run(
            [*shell_command, str(SH_RUNNER_PATH), *arguments],
            cwd=project_directory,
            env={**clean_environment, **(extra_environment or {})},
            input=stdin_text,
            capture_output=True,
            text=True,
            timeout=60,
        )
        return RunnerResult(completed.returncode, completed.stdout, completed.stderr)

    return run
