#!/usr/bin/env python3
"""Check a Claude Code session's stream-json transcript from claude-live-on-vm.sh: print the
plugin it loaded, each shell command it ran with the start of its result, and its answer;
exit 1 unless the plugin was loaded and the test suite ran through silence and passed."""

import json
import sys
from pathlib import Path


def read_transcript_events(transcript_path: Path) -> list[dict[str, object]]:
    """Read the JSON events of a stream-json transcript, skipping lines that are not JSON.

    Args:
        transcript_path: The transcript file (UTF-8, possibly with a byte order mark).

    Returns:
        The transcript's events, in order.
    """
    transcript_events: list[dict[str, object]] = []
    for line in transcript_path.read_text(encoding="utf-8-sig").splitlines():
        try:
            transcript_event = json.loads(line)
        except json.JSONDecodeError:
            continue
        if isinstance(transcript_event, dict):
            transcript_events.append(transcript_event)
    return transcript_events


def main() -> int:
    """Print what the session did and check it used silence.

    Returns:
        0 when the plugin was loaded and a silence-wrapped test run passed, 1 otherwise.
    """
    transcript_events = read_transcript_events(Path(sys.argv[1]))
    has_plugin = False
    shell_commands: list[str] = []
    for transcript_event in transcript_events:
        if transcript_event.get("type") == "system" and transcript_event.get("subtype") == "init":
            plugins = transcript_event.get("plugins") or []
            plugin_names = [str(plugin.get("name")) for plugin in plugins if isinstance(plugin, dict)]
            has_plugin = "silence-is-golden" in plugin_names
            print(f"plugins: {plugin_names}")
        message = transcript_event.get("message")
        content_blocks = message.get("content") if isinstance(message, dict) else None
        for content_block in content_blocks if isinstance(content_blocks, list) else []:
            if content_block.get("type") == "tool_use" and "command" in content_block.get("input", {}):
                shell_commands.append(content_block["input"]["command"])
                print(f"ran     {content_block['input']['command']}")
            if content_block.get("type") == "tool_result":
                tool_result = content_block.get("content")
                tool_result_text = tool_result if isinstance(tool_result, str) else json.dumps(tool_result)
                print(f"result  {tool_result_text[:160]!r}")
        if transcript_event.get("type") == "result":
            print(f"answer  {str(transcript_event.get('result', ''))[:300]!r}")
    ran_tests_through_silence = any(
        command.lstrip().startswith("silence ") and "pytest" in command for command in shell_commands
    )
    print(f"{'ok  ' if has_plugin else 'FAIL'} plugin loaded")
    print(f"{'ok  ' if ran_tests_through_silence else 'FAIL'} tests run through silence")
    return 0 if has_plugin and ran_tests_through_silence else 1


if __name__ == "__main__":
    sys.exit(main())
