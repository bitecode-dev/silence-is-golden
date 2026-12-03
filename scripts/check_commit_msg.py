#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.13"
# ///
"""commit-msg hook: refuse agent attribution in a commit message.

Commits carry the author's identity alone. This rejects a message holding a
Co-Authored-By trailer that names an AI agent, a "Generated with ..." line,
an agent vendor's address or URL, or an AI model or agent name ("Claude
Opus 5.5", "Claude Code", "gpt-5"). File names stay allowed (CLAUDE.md,
.claude/), and so does the Opus audio codec ("libopus", "opus 1.4").

Git hands the hook the raw message file: comment lines and the `commit -v`
diff below the scissors line are dropped before checking.

Usage: check_commit_msg.py <message-file>
"""

import re
import sys
from pathlib import Path

SCISSORS = "# ------------------------ >8 ------------------------"
AGENTS = (
    r"claude|anthropic|openai|chatgpt|gpt|codex|copilot|gemini|cursor|aider"
    r"|devin|windsurf|llm|\bai\b|\bbot\b|\[bot\]"
)
RULES: tuple[tuple[str, re.Pattern[str]], ...] = (
    ("agent co-author trailer", re.compile(rf"^\s*co-authored-by:.*({AGENTS})", re.I)),
    (
        "generated-by line",
        re.compile(
            r"generated (with|by)\W{0,3}(an? )?(claude|ai|chatgpt|copilot|codex|gemini|cursor|llm|agent)\b",
            re.I,
        ),
    ),
    ("robot emoji", re.compile("\N{ROBOT FACE}")),
    (
        "agent vendor address",
        re.compile(r"@(anthropic|openai)\.com|claude\.(ai|com)/|chatgpt\.com/", re.I),
    ),
    ("agent name", re.compile(r"(?<![./\w-])claude\b(?!\.(local\.)?md\b)", re.I)),
    ("agent vendor", re.compile(r"\b(anthropic|openai|chatgpt|copilot)\b", re.I)),
    (
        "model name",
        re.compile(r"\b(opus|sonnet|haiku|fable)[ -]?[4-9](\.\d+)?\b|\bgpt-?[3-9]|\bgemini[ -]\d", re.I),
    ),
)


def message_lines(text: str) -> list[tuple[int, str]]:
    """The lines git keeps in the commit, with their 1-based line numbers.

    Args:
        text: The raw message file as git wrote it.

    Returns:
        (line number, line) pairs, comment lines and the verbose diff left out.
    """
    kept = []
    for number, line in enumerate(text.splitlines(), start=1):
        if line == SCISSORS:
            break
        if not line.startswith("#"):
            kept.append((number, line))
    return kept


def violations(text: str) -> list[str]:
    """Every line of a commit message that carries agent attribution.

    Args:
        text: The raw message file as git wrote it.

    Returns:
        One "line N (rule): text" entry per offending line, empty when clean.
    """
    found = []
    for number, line in message_lines(text):
        for label, pattern in RULES:
            if pattern.search(line):
                found.append(f"line {number} ({label}): {line.strip()}")
                break
    return found


def main() -> int:
    """Check the message file named on the command line.

    Returns:
        0 when the message is clean, 1 when it carries agent attribution.
    """
    if len(sys.argv) != 2:  # noqa: PLR2004 - the script name and one file
        print("usage: check_commit_msg.py <message-file>", file=sys.stderr)
        return 2
    found = violations(Path(sys.argv[1]).read_text(encoding="utf-8", errors="replace"))
    if not found:
        return 0
    print("Commit message carries agent attribution:", file=sys.stderr)
    for entry in found:
        print(f"  {entry}", file=sys.stderr)
    print(
        "Commits carry the author's identity alone: drop the trailer or the name and"
        " commit again. Reword a genuine mention instead of bypassing with --no-verify.",
        file=sys.stderr,
    )
    return 1


if __name__ == "__main__":
    sys.exit(main())
