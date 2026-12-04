import json
import subprocess
from pathlib import Path

import pytest
from conftest import HOOK_PATH, REPOSITORY_ROOT


def run_hook(command: str, working_directory: Path, environment: dict[str, str]) -> subprocess.CompletedProcess[str]:
    hook_input = {
        "session_id": "test",
        "cwd": str(working_directory),
        "hook_event_name": "PreToolUse",
        "tool_name": "Bash",
        "tool_input": {"command": command, "description": 'a "quoted" description with "command": inside'},
    }
    return subprocess.run(
        ["sh", str(HOOK_PATH)],
        input=json.dumps(hook_input),
        capture_output=True,
        text=True,
        env=environment,
        timeout=30,
    )


@pytest.fixture
def hook_environment(clean_environment: dict[str, str]) -> dict[str, str]:
    """The runner on PATH, as an installed one would be."""
    return {**clean_environment, "PATH": f"{REPOSITORY_ROOT / 'bin'}:{clean_environment['PATH']}"}


@pytest.mark.parametrize(
    "command",
    [
        "pytest -q",
        "uv run pytest tests/test_x.py",
        "cd web && npm install",
        "FOO=1 timeout 60 cargo test --all",
        "git status; ruff check .",
        "npm run lint",
        "env CI=1 go test ./...",
        "bimq run --quick -- uv run ty check",
        "python3 -m mypy src",
        "ls\npytest",
        "uv run --with pytest pytest -q",
        "uvx --with pytest-xdist pytest -n 4",
        "podman exec bench sh -c 'cd /work/ripgrep && cargo test --workspace'",
        "docker exec -it -w /app web pytest -q",
        "ssh -p 2222 -o BatchMode=yes deploy@host 'cd app && npm ci'",
        'bash -lc "cd /work && cargo build --release"',
        "ssh host \"podman exec api sh -c 'uv run pytest'\"",
        "uv run --frozen --python=3.14 ruff check .",
    ],
)
def test_noisy_command_without_the_runner_is_refused(command, project_directory, hook_environment):
    completed = run_hook(command, project_directory, hook_environment)

    assert completed.returncode == 2
    assert "silence " in completed.stderr


@pytest.mark.parametrize(
    "command",
    [
        "silence pytest uv run pytest -q",
        "bimq run -- silence gate just gate",
        "TZ=UTC silence test npm test",
        "scripts/quiet.sh ruff ruff check .",
        "git status && ls -la",
        "pytest --version",
        "echo 'then run pytest; and make'",
        'git commit -m "make the tests pass"',
        "cat > notes.md <<'EOF'\nmake sure pytest runs\nnpm install\nEOF",
        "silence lint npm run lint && silence test npm test",
        "uv run --with rich python script.py",
        "podman exec bench sh -c 'cd /work/ripgrep && silence cargo-test cargo test'",
        "ssh host ls -la /var/log",
        "podman exec -w /work bench cat Cargo.toml",
        "sh -c 'echo building'",
        "silence remote-tests ssh host 'cargo test'",
    ],
)
def test_quiet_or_harmless_command_is_allowed(command, project_directory, hook_environment):
    completed = run_hook(command, project_directory, hook_environment)

    assert completed.returncode == 0, completed.stderr


def test_suggestion_names_the_tool_behind_its_launcher(project_directory, hook_environment):
    completed = run_hook("uv run pytest -x", project_directory, hook_environment)

    assert "silence pytest uv run pytest -x" in completed.stderr


def test_project_settings_can_disable_extend_and_except(project_directory, hook_environment):
    settings_file = project_directory / ".silence.toml"
    settings_file.write_text("enforce_extra = '^terraform plan'\nenforce_except = '^pytest tests/test_one.py'\n")

    assert run_hook("terraform plan", project_directory, hook_environment).returncode == 2
    assert run_hook("pytest tests/test_one.py", project_directory, hook_environment).returncode == 0
    settings_file.write_text("enforce = false\n")
    assert run_hook("pytest", project_directory, hook_environment).returncode == 0


def test_environment_variable_disables_enforcement(project_directory, hook_environment):
    completed = run_hook("pytest", project_directory, {**hook_environment, "SILENCE_ENFORCE": "0"})

    assert completed.returncode == 0


def test_without_any_runner_installed_nothing_is_refused(project_directory, clean_environment):
    environment = {**clean_environment, "PATH": "/usr/bin:/bin"}

    assert run_hook("pytest", project_directory, environment).returncode == 0


def test_session_start_names_the_runner(project_directory, hook_environment):
    completed = subprocess.run(
        ["sh", str(HOOK_PATH.parent / "session-start.sh")],
        cwd=project_directory,
        env=hook_environment,
        capture_output=True,
        text=True,
        check=True,
    )

    assert "`silence <label> <command...>`" in completed.stdout


def test_suggestion_keeps_the_command_as_written_and_redirections_whole(project_directory, hook_environment):
    completed = run_hook("uvx pytest -q 2>&1 | tail -n 40", project_directory, hook_environment)

    assert completed.returncode == 2
    assert "  silence pytest uvx pytest -q 2>&1\n" in completed.stderr


def test_a_command_inside_another_one_is_refused_with_where_silence_goes(project_directory, hook_environment):
    completed = run_hook("podman exec bench sh -c 'cd /work && cargo test'", project_directory, hook_environment)

    assert completed.returncode == 2
    assert "  silence cargo-test cargo test\n" in completed.stderr
    assert "put silence in there" in completed.stderr


# Each agent's tool call as its hook receives it: (agent, hook event, shell tool name).
AGENT_SHELL_TOOL_CALLS = [
    ("claude-code", "PreToolUse", "Bash"),
    ("codex", "PreToolUse", "Bash"),
    ("gemini-cli", "BeforeTool", "run_shell_command"),
]


def run_hook_as_agent(
    command: str, hook_event: str, shell_tool_name: str, working_directory: Path, environment: dict[str, str]
) -> subprocess.CompletedProcess[str]:
    """Run the hook with one agent's shell tool call: the same script serves the three."""
    hook_input = {
        "session_id": "test",
        "cwd": str(working_directory),
        "hook_event_name": hook_event,
        "tool_name": shell_tool_name,
        "tool_input": {"command": command},
    }
    return subprocess.run(
        ["sh", str(HOOK_PATH)],
        input=json.dumps(hook_input),
        capture_output=True,
        text=True,
        env=environment,
        timeout=30,
    )


@pytest.mark.parametrize(("agent", "hook_event", "shell_tool_name"), AGENT_SHELL_TOOL_CALLS)
def test_each_agent_is_refused_a_bare_test_suite_with_exit_2_and_the_reason_on_stderr(
    agent: str, hook_event: str, shell_tool_name: str, tmp_path: Path, hook_environment: dict[str, str]
):
    result = run_hook_as_agent("uv run pytest", hook_event, shell_tool_name, tmp_path, hook_environment)

    assert result.returncode == 2, agent
    assert "silence pytest uv run pytest" in result.stderr
    assert result.stdout == ""


@pytest.mark.parametrize(("agent", "hook_event", "shell_tool_name"), AGENT_SHELL_TOOL_CALLS)
def test_each_agent_may_run_a_wrapped_test_suite_and_the_hook_prints_nothing(
    agent: str, hook_event: str, shell_tool_name: str, tmp_path: Path, hook_environment: dict[str, str]
):
    result = run_hook_as_agent("silence pytest uv run pytest", hook_event, shell_tool_name, tmp_path, hook_environment)

    assert result.returncode == 0, agent
    assert result.stdout == ""
    assert result.stderr == ""


def test_the_gemini_extension_runs_the_shared_hook_on_its_shell_tool():
    gemini_hooks = json.loads((REPOSITORY_ROOT / "hooks" / "hooks.json").read_text())["hooks"]
    (before_tool_group,) = gemini_hooks["BeforeTool"]
    (hook_definition,) = before_tool_group["hooks"]

    assert before_tool_group["matcher"] == "^run_shell_command$"
    assert hook_definition["command"] == 'sh "${extensionPath}/plugin/hooks/require-silence.sh"'
    assert (REPOSITORY_ROOT / "plugin" / "hooks" / "require-silence.sh").is_file()
    assert hook_definition["timeout"] >= 1000, "Gemini counts timeouts in milliseconds"
