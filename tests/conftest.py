import os
import shutil
import subprocess
from dataclasses import dataclass
from pathlib import Path

import pytest

REPOSITORY_ROOT = Path(__file__).resolve().parent.parent
SH_RUNNER_PATH = REPOSITORY_ROOT / "bin" / "silence"
HOOK_PATH = REPOSITORY_ROOT / "plugin" / "hooks" / "require-silence.sh"

# Every POSIX shell the runner promises to work with that this machine has.
POSIX_SHELL_COMMANDS = [
    shell_command
    for shell_command in (["dash"], ["bash", "--posix"], ["busybox", "sh"], ["zsh", "--emulate", "sh"])
    if shutil.which(shell_command[0])
]


@dataclass(frozen=True, slots=True)
class RunnerResult:
    exit_status: int
    stdout: str
    stderr: str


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
