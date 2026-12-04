import os
import re
import signal
import subprocess
import sys
import time
from pathlib import Path

import pytest

from conftest import SH_RUNNER_PATH, read_shell_working_directory, with_forward_slashes


def test_success_prints_one_line_and_logs_the_output(run_silence, project_directory: Path):
    result = run_silence("greet", "sh", "-c", "echo hello; echo oops >&2")

    assert result.exit_status == 0
    assert re.fullmatch(r"ok   greet \(\d+s\)\n", result.stdout)
    assert result.stderr == ""
    assert (project_directory / "var/tmp/greet.log").read_text() == "hello\noops\n"


def test_stopping_the_progress_watcher_prints_nothing(run_silence):
    # Stopped while it sleeps, dash's watcher used to print "Terminated" (one run in three).
    for _ in range(4):
        result = run_silence("--every", "1", "slow", "sleep", "1.4")

        assert result.exit_status == 0
        assert result.stderr == ""


def test_failure_prints_the_log_path_and_its_tail_and_keeps_the_exit_status(run_silence, project_directory: Path):
    result = run_silence("--tail", "3", "count", "sh", "-c", "seq 1 10; exit 7")

    assert result.exit_status == 7
    first_line, *tail_lines = result.stdout.splitlines()
    assert first_line.startswith("FAIL count (exit 7, ")
    assert with_forward_slashes(first_line).endswith(
        with_forward_slashes(f"full output: {project_directory}/var/tmp/count.log")
    )
    assert tail_lines == ["8", "9", "10"]


def test_command_gets_the_environment_stdin_arguments_and_working_directory(run_silence, project_directory: Path):
    (project_directory / "sub").mkdir()
    result = run_silence(
        "proxy",
        "sh",
        "-c",
        'read line; printf "%s|%s|%s|%s\\n" "$line" "$MY_VARIABLE" "$1" "$(pwd)"',
        "script-name",
        "an argument with spaces",
        extra_environment={"MY_VARIABLE": "kept"},
        stdin_text="from stdin\n",
    )

    assert result.exit_status == 0
    logged = (project_directory / "var/tmp/proxy.log").read_text()
    assert logged == f"from stdin|kept|an argument with spaces|{read_shell_working_directory(project_directory)}\n"


def test_missing_program_fails_with_127(run_silence):
    result = run_silence("missing", "no-such-program-anywhere")

    assert result.exit_status == 127
    assert "no-such-program-anywhere" in result.stdout


def test_progress_line_shows_the_latest_count_without_escape_codes(run_silence):
    result = run_silence(
        "--every",
        "1",
        "slow",
        "sh",
        "-c",
        r'for i in 1 2 3; do printf "\033[32m%s/3 done\033[0m\n" $i; sleep 1; done',
    )

    progress_lines = [line for line in result.stdout.splitlines() if line.startswith("...")]
    assert progress_lines
    assert all(re.fullmatch(r"\.\.\.  slow \d+s: [123]/3 done", line) for line in progress_lines)
    assert result.stdout.splitlines()[-1].startswith("ok   slow")


def test_fast_command_does_not_wait_for_the_progress_interval(run_silence):
    started = time.monotonic()
    result = run_silence("fast", "true")

    assert result.exit_status == 0
    assert time.monotonic() - started < 5


def test_verbose_streams_the_output_and_still_logs_it(run_silence, project_directory: Path):
    result = run_silence(
        "stream", "sh", "-c", "echo one; sleep 0.3; echo two; exit 3", extra_environment={"CI": "true"}
    )

    assert result.exit_status == 3
    assert result.stdout.startswith("one\ntwo\nFAIL stream (exit 3")
    assert (project_directory / "var/tmp/stream.log").read_text() == "one\ntwo\n"


def test_quiet_option_wins_over_ci(run_silence):
    result = run_silence("-q", "hush", "echo", "noise", extra_environment={"CI": "true"})

    assert "noise" not in result.stdout


def test_previous_logs_rotate_and_keep_only_the_configured_count(run_silence, project_directory: Path):
    for run_number in range(1, 5):
        run_silence("--keep", "2", "again", "echo", f"run {run_number}")

    log_directory = project_directory / "var/tmp"
    assert sorted(path.name for path in log_directory.iterdir()) == ["again.1.log", "again.2.log", "again.log"]
    assert (log_directory / "again.log").read_text() == "run 4\n"
    assert (log_directory / "again.1.log").read_text() == "run 3\n"
    assert (log_directory / "again.2.log").read_text() == "run 2\n"


def test_previous_log_over_max_size_is_dropped(run_silence, project_directory: Path):
    run_silence("--max-size", "1K", "big", "sh", "-c", "head -c 5000 /dev/zero")
    run_silence("--max-size", "1K", "big", "true")

    assert not (project_directory / "var/tmp/big.1.log").exists()


def test_previous_logs_older_than_max_age_are_deleted(run_silence, project_directory: Path):
    log_directory = project_directory / "var/tmp"
    log_directory.mkdir(parents=True)
    old_log = log_directory / "other.1.log"
    old_log.write_text("old\n")
    ten_days_ago = time.time() - 10 * 86400
    os.utime(old_log, (ten_days_ago, ten_days_ago))
    current_log = log_directory / "other.log"
    current_log.write_text("current\n")
    os.utime(current_log, (ten_days_ago, ten_days_ago))

    run_silence("--max-age", "7", "unrelated", "true")

    assert not old_log.exists()
    assert current_log.exists()


def test_settings_precedence_is_option_then_environment_then_project_then_user(
    run_silence, project_directory: Path, clean_environment: dict[str, str]
):
    user_settings_file = Path(clean_environment["XDG_CONFIG_HOME"]) / "silence" / "config.toml"
    user_settings_file.parent.mkdir(parents=True)
    user_settings_file.write_text("tail = 1\nevery = 2\nkeep = 3\nmax_age = 4\n")
    (project_directory / ".silence.toml").write_text("# project\nevery = '5'\nkeep = \"6\"\nmax_age = 7\n")

    result = run_silence("--max-age", "9", "--show-config", extra_environment={"SILENCE_KEEP": "8"})

    settings_lines = {line.split()[0]: line for line in result.stdout.splitlines() if re.match(r"\w+ += ", line)}
    assert with_forward_slashes(settings_lines["tail"]).endswith(with_forward_slashes(f"= 1   ({user_settings_file})"))
    assert with_forward_slashes(settings_lines["every"]).endswith(
        with_forward_slashes(f"= 5   ({project_directory}/.silence.toml)")
    )
    assert settings_lines["keep"].endswith("= 8   (env SILENCE_KEEP)")
    assert settings_lines["max_age"].endswith("= 9   (option --max-age)")


def test_log_dir_placeholders_and_older_quiet_variables(run_silence, project_directory: Path, tmp_path: Path):
    result = run_silence(
        "placed",
        "echo",
        "x",
        extra_environment={"QUIET_LOG_DIR": str(tmp_path / "logs" / "{project}"), "QUIET_TAIL": "1"},
    )

    assert result.exit_status == 0
    assert (tmp_path / "logs" / project_directory.name / "placed.log").read_text() == "x\n"


def test_label_with_slashes_becomes_one_file_name(run_silence, project_directory: Path):
    run_silence("web/unit tests", "true")

    assert (project_directory / "var/tmp/web-unit-tests.log").exists()


def test_usage_errors_exit_2(run_silence):
    assert run_silence("only-a-label").exit_status == 2
    assert run_silence("--frobnicate", "label", "true").exit_status == 2
    assert run_silence("--tail", "many", "label", "true").exit_status == 2
    assert run_silence("--max-size", "lots", "label", "true").exit_status == 2


def test_double_dash_ends_the_options(run_silence, project_directory: Path):
    result = run_silence("--", "--weird-label", "echo", "x")

    assert result.exit_status == 0
    assert (project_directory / "var/tmp/--weird-label.log").read_text() == "x\n"


@pytest.mark.skipif(
    sys.platform == "win32", reason="Windows has no catchable SIGTERM: Python's send_signal terminates the process"
)
def test_sigterm_stops_the_whole_command_tree(project_directory: Path, clean_environment: dict[str, str]):
    marker = f"sleep 77.{os.getpid()}"
    runner = subprocess.Popen(
        ["sh", str(SH_RUNNER_PATH), "--every", "0", "tree", "sh", "-c", f"{marker}; echo never"],
        cwd=project_directory,
        env=clean_environment,
        stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL,
        text=True,
    )
    time.sleep(1)
    runner.send_signal(signal.SIGTERM)
    stdout, _ = runner.communicate(timeout=10)

    assert runner.returncode == 143
    assert stdout.startswith("FAIL tree (exit 143")
    time.sleep(0.3)
    surviving = subprocess.run(["pgrep", "-x", "-f", marker], capture_output=True, text=True).stdout
    assert surviving == ""


def test_descendant_lookup_handles_a_large_process_table():
    """The pathological case of the tree walk: 100 000 processes in one chain."""
    process_count = 100_000
    process_table = "".join(f"{pid} {pid - 1} sh\n" for pid in range(2, process_count + 1))
    awk_program = SH_RUNNER_PATH.read_text().split('-v wanted_name="${2:-}" \'', 1)[1].split("'", 1)[0]

    started = time.monotonic()
    completed = subprocess.run(
        ["awk", "-v", "root_pid=1", awk_program], input=process_table, capture_output=True, text=True, check=True
    )

    assert len(completed.stdout.splitlines()) == process_count - 1
    assert time.monotonic() - started < 10


def test_a_windows_drive_log_dir_is_absolute_and_not_prefixed_with_the_project(run_silence, project_directory: Path):
    # Git Bash on Windows: git rev-parse --show-toplevel prints C:/Users/..., not /c/Users/...
    result = run_silence("fails", "sh", "-c", "exit 3", extra_environment={"SILENCE_LOG_DIR": "C:/logs"})

    assert result.exit_status == 3
    assert "full output: C:/logs/fails.log" in result.stdout
