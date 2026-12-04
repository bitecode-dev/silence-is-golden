import json
import os
import subprocess
import sys
import tarfile
from pathlib import Path

from conftest import run_with_lf_stdin, with_forward_slashes

REPOSITORY_ROOT = Path(__file__).resolve().parent.parent
INSTALL_SCRIPT_PATH = REPOSITORY_ROOT / "install.sh"
NPM_PACKAGE_NAME = "silence-is-golden-cli"


def build_local_npm_registry(registry_directory: Path, versions: list[str]) -> None:
    """Lay out a folder as the npm registry's URLs install.sh reads, holding this checkout's
    bin/silence under each version; the last one is the latest."""
    package_directory = registry_directory / NPM_PACKAGE_NAME
    (package_directory / "-").mkdir(parents=True)
    for version in versions:
        with tarfile.open(package_directory / "-" / f"{NPM_PACKAGE_NAME}-{version}.tgz", "w:gz") as package_archive:
            package_archive.add(REPOSITORY_ROOT / "bin" / "silence", arcname="package/bin/silence")
    (package_directory / "latest").write_text(json.dumps({"name": NPM_PACKAGE_NAME, "version": versions[-1]}))


def run_install_script(registry_directory: Path, install_directory: Path, **extra_environment: str):
    """Run install.sh as `curl ... | sh` does (the script on stdin), against a local registry."""
    return run_with_lf_stdin(
        ["sh"],
        stdin_text=INSTALL_SCRIPT_PATH.read_text(),
        env={
            **os.environ,
            "SILENCE_REGISTRY": registry_directory.as_uri(),
            "SILENCE_INSTALL_DIR": str(install_directory),
            **extra_environment,
        },
        timeout=60,
        check=False,
    )


def test_installs_the_latest_release_and_it_runs(tmp_path: Path):
    build_local_npm_registry(tmp_path / "registry", ["0.0.1", "0.0.2"])
    install_directory = tmp_path / "bin"

    result = run_install_script(tmp_path / "registry", install_directory)

    assert result.returncode == 0, result.stderr
    installed_runner = install_directory / "silence"
    assert with_forward_slashes(f"in {installed_runner}") in with_forward_slashes(result.stdout)
    assert installed_runner.read_bytes() == (REPOSITORY_ROOT / "bin" / "silence").read_bytes()
    assert os.access(installed_runner, os.X_OK)
    # Windows runs no script by its shebang: Git Bash's sh runs it there, as its shims do.
    runner_command = ["sh", str(installed_runner)] if sys.platform == "win32" else [str(installed_runner)]
    run = subprocess.run([*runner_command, "probe", "true"], cwd=tmp_path, capture_output=True, text=True, check=False)
    assert run.stdout.startswith("ok   probe")


def test_says_when_the_install_folder_is_not_on_path(tmp_path: Path):
    build_local_npm_registry(tmp_path / "registry", ["0.0.1"])

    result = run_install_script(tmp_path / "registry", tmp_path / "elsewhere")

    assert result.returncode == 0, result.stderr
    assert "is not on your PATH" in result.stdout


def test_an_unknown_version_fails_and_installs_nothing(tmp_path: Path):
    build_local_npm_registry(tmp_path / "registry", ["0.0.1"])
    install_directory = tmp_path / "bin"

    result = run_install_script(tmp_path / "registry", install_directory, SILENCE_VERSION="9.9.9")

    assert result.returncode == 1
    assert "cannot download silence-is-golden-cli 9.9.9" in result.stderr
    assert not (install_directory / "silence").exists()
