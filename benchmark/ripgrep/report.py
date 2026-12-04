#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.10"
# ///
"""Summarize a ripgrep benchmark (one session without silence, one with) and draw its charts.

Usage: report.py <results_dir> <assets_dir>

Reads `<condition>.jsonl` (the session's stream-json transcript) and
`<condition>.environment.json` (what run.sh recorded) for the conditions `plain` and `silence`,
writes `<results_dir>/summary.json`, and draws the token and time charts, in a light and a dark
version, into `<assets_dir>`.
"""

import json
import sys
from dataclasses import asdict, dataclass
from pathlib import Path

CONDITIONS = ("plain", "silence")
CONDITION_LABEL_BY_CONDITION = {"plain": "Without silence", "silence": "With silence"}
CREDENTIALS_PATH = Path.home() / ".claude" / ".credentials.json"


@dataclass(frozen=True, slots=True)
class BenchmarkSession:
    """What one agent session cost to build and test ripgrep, as its transcript reports it."""

    condition: str
    environment: dict[str, str]
    model: str
    input_tokens: int
    cache_creation_input_tokens: int
    cache_read_input_tokens: int
    output_tokens: int
    total_tokens: int
    cost_usd: float
    duration_seconds: float
    turn_count: int
    tool_call_count: int
    tool_output_characters: int
    final_answer: str


@dataclass(frozen=True, slots=True)
class ChartTheme:
    """The colors of one chart variant (light or dark)."""

    surface: str
    text_primary: str
    text_secondary: str
    baseline: str
    bar_color_by_condition: dict[str, str]


LIGHT_THEME = ChartTheme(
    surface="#ffffff",
    text_primary="#191919",
    text_secondary="#666666",
    baseline="#bdbdbd",
    bar_color_by_condition={"plain": "#f47230", "silence": "#257de0"},
)
DARK_THEME = ChartTheme(
    surface="#191919",
    text_primary="#efefef",
    text_secondary="#9c9c9c",
    baseline="#4a4a4a",
    bar_color_by_condition={"plain": "#e76624", "silence": "#338ced"},
)


def read_transcript_events(transcript_path: Path) -> list[dict]:
    """Read the JSON events of a stream-json transcript, skipping lines that are not JSON.

    Args:
        transcript_path: Path of the session's `.jsonl` transcript.

    Returns:
        The decoded events, in order.
    """
    transcript_events = []
    for line in transcript_path.read_text().splitlines():
        try:
            transcript_events.append(json.loads(line))
        except json.JSONDecodeError:
            continue
    return transcript_events


def count_tool_calls_and_output_characters(transcript_events: list[dict]) -> tuple[int, int]:
    """Count the session's tool calls, and the characters their results put in its context.

    Args:
        transcript_events: The session's decoded stream-json events.

    Returns:
        The number of tool calls and the total length of the tool results' text.
    """
    tool_call_count = 0
    tool_output_characters = 0
    for transcript_event in transcript_events:
        message_content = (transcript_event.get("message") or {}).get("content")
        if not isinstance(message_content, list):
            continue
        for content_block in message_content:
            if content_block.get("type") == "tool_use":
                tool_call_count += 1
            elif content_block.get("type") == "tool_result":
                tool_result_content = content_block.get("content")
                if isinstance(tool_result_content, str):
                    tool_output_characters += len(tool_result_content)
                elif isinstance(tool_result_content, list):
                    tool_output_characters += sum(len(part.get("text", "")) for part in tool_result_content)
    return tool_call_count, tool_output_characters


def summarize_benchmark_session(results_dir: Path, condition: str) -> BenchmarkSession:
    """Summarize one condition's session from its transcript and its recorded environment.

    Args:
        results_dir: Directory holding the run's transcripts and environment files.
        condition: `plain` or `silence`.

    Returns:
        The session's tokens, cost, time and tool use, for the model the benchmark asked for.

    Raises:
        ValueError: The transcript has no final result event (the session did not finish).
    """
    environment = json.loads((results_dir / f"{condition}.environment.json").read_text())
    transcript_events = read_transcript_events(results_dir / f"{condition}.jsonl")
    result_event = next((event for event in transcript_events if event.get("type") == "result"), None)
    if result_event is None:
        raise ValueError(f"{condition}.jsonl has no result event: the session did not finish")
    model = environment["model"]
    model_usage = result_event["modelUsage"][model]
    tool_call_count, tool_output_characters = count_tool_calls_and_output_characters(transcript_events)
    token_counts = (
        model_usage["inputTokens"],
        model_usage["cacheCreationInputTokens"],
        model_usage["cacheReadInputTokens"],
        model_usage["outputTokens"],
    )
    return BenchmarkSession(
        condition=condition,
        environment=environment,
        model=model,
        input_tokens=token_counts[0],
        cache_creation_input_tokens=token_counts[1],
        cache_read_input_tokens=token_counts[2],
        output_tokens=token_counts[3],
        total_tokens=sum(token_counts),
        cost_usd=round(result_event["total_cost_usd"], 4),
        duration_seconds=round(result_event["duration_ms"] / 1000, 1),
        turn_count=result_event["num_turns"],
        tool_call_count=tool_call_count,
        tool_output_characters=tool_output_characters,
        final_answer=result_event.get("result", ""),
    )


def ensure_no_access_token_in_results(results_dir: Path) -> None:
    """Refuse to go on if the access token the sessions ran with appears in a result file.

    The sessions got the token in their environment; a session that printed its environment
    would have put it in its transcript, which is meant to be published.

    Args:
        results_dir: Directory holding the run's transcripts and environment files.

    Raises:
        SystemExit: A result file contains the token (its name is given, never the token).
    """
    oauth_credentials = json.loads(CREDENTIALS_PATH.read_text())["claudeAiOauth"]
    secret_values = [oauth_credentials["accessToken"], oauth_credentials["refreshToken"]]
    for result_file in results_dir.iterdir():
        result_file_text = result_file.read_text(errors="replace")
        if any(secret_value in result_file_text for secret_value in secret_values):
            raise SystemExit(f"report.py: {result_file} contains a credential: do not publish it")


def format_token_count(token_count: int) -> str:
    """Format a token count compactly (`1.23M`, `456k`, `789`).

    Args:
        token_count: Number of tokens.

    Returns:
        The count with a k or M suffix where it helps reading.
    """
    if token_count >= 1_000_000:
        return f"{token_count / 1_000_000:.2f}M"
    if token_count >= 1_000:
        return f"{token_count / 1_000:.0f}k"
    return str(token_count)


def format_duration(duration_seconds: float) -> str:
    """Format a duration as minutes and seconds (`7 min 05 s`).

    Args:
        duration_seconds: Duration in seconds.

    Returns:
        The duration for a chart label.
    """
    minutes, seconds = divmod(round(duration_seconds), 60)
    return f"{minutes} min {seconds:02d} s"


def render_rounded_bar(x: float, y: float, width: float, height: float, color: str) -> str:
    """Render a horizontal bar square at the baseline and rounded (4 px) at its data end.

    Args:
        x: Baseline position.
        y: Top of the bar.
        width: Bar length.
        height: Bar thickness.
        color: Fill color.

    Returns:
        The SVG path element.
    """
    radius = min(4.0, width / 2)
    end = x + width
    return (
        f'<path fill="{color}" d="M{x:.1f},{y:.1f} H{end - radius:.1f} '
        f"Q{end:.1f},{y:.1f} {end:.1f},{y + radius:.1f} V{y + height - radius:.1f} "
        f'Q{end:.1f},{y + height:.1f} {end - radius:.1f},{y + height:.1f} H{x:.1f} Z"/>'
    )


def render_condition_comparison_chart(
    title: str,
    subtitle: str,
    value_by_condition: dict[str, float],
    value_label_by_condition: dict[str, str],
    theme: ChartTheme,
) -> str:
    """Render a horizontal bar chart comparing the two conditions on one measure, as SVG.

    Args:
        title: Chart title, naming the measure.
        subtitle: Second line: the change and what was run.
        value_by_condition: The measure for `plain` and `silence`.
        value_label_by_condition: The label printed after each bar.
        theme: Light or dark colors.

    Returns:
        A standalone SVG document.
    """
    chart_width, label_column_width, value_label_width = 680, 150, 210
    bar_height, bar_gap, plot_top = 30, 14, 70
    plot_width = chart_width - label_column_width - value_label_width - 24
    largest_value = max(value_by_condition.values())
    chart_height = plot_top + len(CONDITIONS) * (bar_height + bar_gap) + 10
    font = "font-family=\"-apple-system, 'Segoe UI', system-ui, Helvetica, Arial, sans-serif\""
    svg_elements = [
        f'<svg xmlns="http://www.w3.org/2000/svg" width="{chart_width}" height="{chart_height}" '
        f'viewBox="0 0 {chart_width} {chart_height}" role="img" aria-label="{title}: {subtitle}">',
        f'<rect width="100%" height="100%" rx="8" fill="{theme.surface}"/>',
        f'<text x="16" y="30" {font} font-size="17" font-weight="600" fill="{theme.text_primary}">{title}</text>',
        f'<text x="16" y="52" {font} font-size="13" fill="{theme.text_secondary}">{subtitle}</text>',
    ]
    baseline_x = 16 + label_column_width
    for condition_index, condition in enumerate(CONDITIONS):
        bar_top = plot_top + condition_index * (bar_height + bar_gap)
        text_y = bar_top + bar_height / 2 + 5
        bar_width = max(2.0, plot_width * value_by_condition[condition] / largest_value)
        svg_elements += [
            f'<text x="{baseline_x - 10}" y="{text_y:.1f}" text-anchor="end" {font} font-size="14" '
            f'fill="{theme.text_primary}">{CONDITION_LABEL_BY_CONDITION[condition]}</text>',
            render_rounded_bar(baseline_x, bar_top, bar_width, bar_height, theme.bar_color_by_condition[condition]),
            f'<text x="{baseline_x + bar_width + 8:.1f}" y="{text_y:.1f}" {font} font-size="14" '
            f'fill="{theme.text_primary}">{value_label_by_condition[condition]}</text>',
        ]
    plot_bottom = plot_top + len(CONDITIONS) * (bar_height + bar_gap) - bar_gap
    svg_elements.append(
        f'<line x1="{baseline_x}" y1="{plot_top - 4}" x2="{baseline_x}" y2="{plot_bottom + 4}" '
        f'stroke="{theme.baseline}" stroke-width="1"/>'
    )
    svg_elements.append("</svg>")
    return "\n".join(svg_elements) + "\n"


def describe_change(plain_value: float, silence_value: float) -> str:
    """Describe how much the silence session saved against the plain one (`-62%`).

    Args:
        plain_value: The measure without silence.
        silence_value: The measure with silence.

    Returns:
        The relative change, signed.
    """
    return f"{(silence_value - plain_value) / plain_value:+.0%}".replace("-", "−")


def write_benchmark_charts(sessions_by_condition: dict[str, BenchmarkSession], assets_dir: Path) -> None:
    """Draw the token and time charts, each in a light and a dark version.

    Args:
        sessions_by_condition: The summarized `plain` and `silence` sessions.
        assets_dir: Directory the SVG files go to (benchmark-{tokens,time}-{light,dark}.svg).
    """
    plain_session, silence_session = sessions_by_condition["plain"], sessions_by_condition["silence"]
    environment = plain_session.environment
    what_ran = f"ripgrep {environment['ripgrep_version']} build + tests, {plain_session.model}"
    token_subtitle = f"{describe_change(plain_session.total_tokens, silence_session.total_tokens)} · {what_ran}"
    time_subtitle = (
        f"{describe_change(plain_session.duration_seconds, silence_session.duration_seconds)} · {what_ran}"
    )
    for theme_name, theme in (("light", LIGHT_THEME), ("dark", DARK_THEME)):
        token_chart = render_condition_comparison_chart(
            "Tokens the agent consumed",
            token_subtitle,
            {condition: session.total_tokens for condition, session in sessions_by_condition.items()},
            {
                condition: f"{format_token_count(session.total_tokens)} tokens · ${session.cost_usd:.2f}"
                for condition, session in sessions_by_condition.items()
            },
            theme,
        )
        time_chart = render_condition_comparison_chart(
            "Time the agent took",
            time_subtitle,
            {condition: session.duration_seconds for condition, session in sessions_by_condition.items()},
            {
                condition: f"{format_duration(session.duration_seconds)} · {session.turn_count} turns"
                for condition, session in sessions_by_condition.items()
            },
            theme,
        )
        (assets_dir / f"benchmark-tokens-{theme_name}.svg").write_text(token_chart)
        (assets_dir / f"benchmark-time-{theme_name}.svg").write_text(time_chart)


def main() -> None:
    """Summarize the benchmark in the given results directory and draw its charts."""
    results_dir, assets_dir = Path(sys.argv[1]), Path(sys.argv[2])
    ensure_no_access_token_in_results(results_dir)
    sessions_by_condition = {
        condition: summarize_benchmark_session(results_dir, condition) for condition in CONDITIONS
    }
    summary = {condition: asdict(session) for condition, session in sessions_by_condition.items()}
    (results_dir / "summary.json").write_text(json.dumps(summary, indent=2) + "\n")
    write_benchmark_charts(sessions_by_condition, assets_dir)
    for session in sessions_by_condition.values():
        print(
            f"{session.condition:8} {session.total_tokens:>10} tokens  ${session.cost_usd:<8} "
            f"{format_duration(session.duration_seconds)}  {session.turn_count} turns  "
            f"{session.tool_call_count} tool calls  {session.tool_output_characters} tool output chars"
        )


if __name__ == "__main__":
    main()
