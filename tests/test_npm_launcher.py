import json
import shutil
import subprocess
import sys
from pathlib import Path

import pytest
from conftest import REPOSITORY_ROOT, run_with_lf_stdin

LAUNCHER_PATH = REPOSITORY_ROOT / "npm" / "dist" / "silence.js"
RUNNER_MODULE_PATH = REPOSITORY_ROOT / "npm" / "dist" / "runner.js"

# What node's path.join puts between the package folder and bin\silence.cmd on this system.
NODE_PATH_SEPARATOR = "\\" if sys.platform == "win32" else "/"

pytestmark = pytest.mark.skipif(
    shutil.which("node") is None or not LAUNCHER_PATH.exists(), reason="needs node and `bun run build`"
)


def call_runner_module(expression: str) -> object:
    script = (
        f"import * as runner from {json.dumps(RUNNER_MODULE_PATH.as_uri())}; console.log(JSON.stringify({expression}));"
    )
    completed = subprocess.run(
        ["node", "--input-type=module", "-e", script], capture_output=True, text=True, check=True
    )
    return json.loads(completed.stdout)


def test_launcher_passes_arguments_environment_stdin_and_exit_status(project_directory: Path, clean_environment):
    completed = run_with_lf_stdin(
        ["node", str(LAUNCHER_PATH), "via-npm", "sh", "-c", 'read line; echo "$line $MY_VARIABLE"; exit 4'],
        stdin_text="from-stdin\n",
        cwd=project_directory,
        env={**clean_environment, "MY_VARIABLE": "kept"},
        timeout=60,
    )

    assert completed.returncode == 4
    assert completed.stdout.startswith("FAIL via-npm (exit 4")
    assert (project_directory / "var/tmp/via-npm.log").read_text() == "from-stdin kept\n"


@pytest.mark.parametrize(
    ("platform", "environment", "expected_runner_kind"),
    [
        ("linux", {}, "sh"),
        ("darwin", {}, "sh"),
        ("win32", {}, "cmd"),
        ("win32", {"MSYSTEM": "MINGW64"}, "sh"),
        ("win32", {"SILENCE_SHELL": "sh"}, "sh"),
        ("linux", {"SILENCE_SHELL": "cmd"}, "cmd"),
        ("linux", {"SILENCE_SHELL": "fish"}, "sh"),
    ],
)
def test_runner_kind_follows_platform_and_overrides(platform, environment, expected_runner_kind):
    chosen = call_runner_module(f"runner.chooseRunnerKind({json.dumps(platform)}, {json.dumps(environment)})")

    assert chosen == expected_runner_kind


def test_cmd_invocation_quotes_only_what_cmd_would_split_or_interpret():
    silence_arguments = ["test", "--tail=1", "npm", "run", "a b", "x&y", 'say "hi"', "", "a=b,c;d"]

    invocation = call_runner_module(
        f'runner.buildRunnerInvocation("cmd", "C:\\\\pkg", {json.dumps(silence_arguments)})'
    )

    assert invocation == {
        "program": "cmd.exe",
        "programArguments": [
            "/d",
            "/s",
            "/c",
            f'""C:\\pkg{NODE_PATH_SEPARATOR}bin{NODE_PATH_SEPARATOR}silence.cmd"'
            ' test --tail=1 npm run "a b" "x&y" "say ""hi""" "" a=b,c;d"',
        ],
        "isVerbatim": True,
    }
