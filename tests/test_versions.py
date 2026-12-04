import json
import re

from conftest import REPOSITORY_ROOT


def read_every_published_version() -> dict[str, str]:
    """Read the version each released artefact announces, keyed by the file announcing it."""
    marketplace = json.loads((REPOSITORY_ROOT / ".claude-plugin" / "marketplace.json").read_text())
    return {
        "pyproject.toml": re.search(r'^version = "([^"]+)"', (REPOSITORY_ROOT / "pyproject.toml").read_text(), re.M)[1],
        "package.json": json.loads((REPOSITORY_ROOT / "package.json").read_text())["version"],
        "plugin.json": json.loads((REPOSITORY_ROOT / "plugin" / ".claude-plugin" / "plugin.json").read_text())[
            "version"
        ],
        "marketplace.json": marketplace["plugins"][0]["version"],
        "gemini-extension.json": json.loads((REPOSITORY_ROOT / "gemini-extension.json").read_text())["version"],
        "bin/silence": re.search(r"^silence_version=(\S+)$", (REPOSITORY_ROOT / "bin" / "silence").read_text(), re.M)[
            1
        ],
        "bin/silence.cmd": re.search(
            r'^set "_silence_version=([^"]+)"', (REPOSITORY_ROOT / "bin" / "silence.cmd").read_text(), re.M
        )[1],
        "__init__.py": re.search(
            r'^__version__ = "([^"]+)"',
            (REPOSITORY_ROOT / "src" / "silence_is_golden" / "__init__.py").read_text(),
            re.M,
        )[1],
    }


def test_every_released_artefact_announces_the_same_version():
    versions_by_file = read_every_published_version()

    assert len(set(versions_by_file.values())) == 1, versions_by_file
