#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.10"
# ///
"""Summarize a ripgrep benchmark (pairs of sessions, one without silence and one with) and chart it.

Usage: report.py <benchmark_dir> <assets_dir>

Each `run-*` directory of `<benchmark_dir>` holds one pair: `<condition>.jsonl` (the session's
stream-json transcript) and `<condition>.environment.json` (what run.sh recorded) for the
conditions `plain` and `silence`. Writes `<benchmark_dir>/summary.json` (every session and the
means) and draws the token and time charts (bars: means, dots: sessions), in a light and a dark
version, into `<assets_dir>`.
"""

import json
import re
import statistics
import sys
from dataclasses import asdict, dataclass
from pathlib import Path

CONDITIONS = ("plain", "silence")
CONDITION_LABEL_BY_CONDITION = {"plain": "Without silence", "silence": "With silence"}
# Anthropic API keys and OAuth tokens all start with this.
ANTHROPIC_CREDENTIAL_PATTERN = re.compile(r"sk-ant-[A-Za-z0-9_-]{8,}")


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
        # Some events carry a message string, not a message object.
        transcript_message = transcript_event.get("message")
        if not isinstance(transcript_message, dict):
            continue
        message_content = transcript_message.get("content")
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


def ensure_no_credential_in_results(results_dir: Path) -> None:
    """Refuse to go on if an Anthropic credential appears in a result file.

    The sessions got their credential in their environment; a session that printed its
    environment would have put it in its transcript, which is meant to be published.

    Args:
        results_dir: Directory holding the run's transcripts and environment files.

    Raises:
        SystemExit: A result file contains a credential (its name is given, never the value).
    """
    for result_file in (path for path in results_dir.rglob("*") if path.is_file()):
        if ANTHROPIC_CREDENTIAL_PATTERN.search(result_file.read_text(errors="replace")):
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
    session_values_by_condition: dict[str, list[float]],
    value_label_by_condition: dict[str, str],
    footnote: str,
    theme: ChartTheme,
) -> str:
    """Render a horizontal bar chart comparing the two conditions on one measure, as SVG.

    Each bar is the mean of the condition's sessions; a dot marks each session.

    Args:
        title: Chart title, naming the measure.
        subtitle: Second line: the change and what was run.
        session_values_by_condition: The measure of every session, for `plain` and `silence`.
        value_label_by_condition: The label printed after each bar.
        footnote: Line under the bars: what was measured and how.
        theme: Light or dark colors.

    Returns:
        A standalone SVG document.
    """
    chart_width, label_column_width, value_label_width = 720, 150, 190
    bar_height, bar_gap, plot_top = 30, 14, 70
    plot_width = chart_width - label_column_width - value_label_width - 24
    largest_value = max(max(session_values) for session_values in session_values_by_condition.values())
    chart_height = plot_top + len(CONDITIONS) * (bar_height + bar_gap) + 34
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
        session_values = session_values_by_condition[condition]
        bar_width = max(2.0, plot_width * statistics.mean(session_values) / largest_value)
        session_dots = [
            f'<circle cx="{baseline_x + plot_width * session_value / largest_value:.1f}" '
            f'cy="{bar_top + bar_height / 2:.1f}" r="4.5" fill="{theme.text_primary}" '
            f'stroke="{theme.surface}" stroke-width="2"/>'
            for session_value in session_values
        ]
        # The labels share one column past the plot, clear of the dots.
        label_x = baseline_x + plot_width + 24
        svg_elements += [
            f'<text x="{baseline_x - 10}" y="{text_y:.1f}" text-anchor="end" {font} font-size="14" '
            f'fill="{theme.text_primary}">{CONDITION_LABEL_BY_CONDITION[condition]}</text>',
            render_rounded_bar(baseline_x, bar_top, bar_width, bar_height, theme.bar_color_by_condition[condition]),
            *session_dots,
            f'<text x="{label_x:.1f}" y="{text_y:.1f}" {font} font-size="14" '
            f'fill="{theme.text_primary}">{value_label_by_condition[condition]}</text>',
        ]
    plot_bottom = plot_top + len(CONDITIONS) * (bar_height + bar_gap) - bar_gap
    svg_elements.append(
        f'<line x1="{baseline_x}" y1="{plot_top - 4}" x2="{baseline_x}" y2="{plot_bottom + 4}" '
        f'stroke="{theme.baseline}" stroke-width="1"/>'
    )
    svg_elements.append(
        f'<text x="16" y="{chart_height - 14}" {font} font-size="12" fill="{theme.text_secondary}">{footnote}</text>'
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


def write_benchmark_charts(sessions_by_condition: dict[str, list[BenchmarkSession]], assets_dir: Path) -> None:
    """Draw the token and time charts, each in a light and a dark version.

    Args:
        sessions_by_condition: The summarized sessions of `plain` and of `silence`.
        assets_dir: Directory the SVG files go to (benchmark-{tokens,time}-{light,dark}.svg).
    """
    tokens_by_condition = {
        condition: [float(session.total_tokens) for session in sessions]
        for condition, sessions in sessions_by_condition.items()
    }
    cost_by_condition = {
        condition: [session.cost_usd for session in sessions] for condition, sessions in sessions_by_condition.items()
    }
    seconds_by_condition = {
        condition: [session.duration_seconds for session in sessions]
        for condition, sessions in sessions_by_condition.items()
    }
    turns_by_condition = {
        condition: [float(session.turn_count) for session in sessions]
        for condition, sessions in sessions_by_condition.items()
    }
    first_session = sessions_by_condition["plain"][0]
    session_count = len(sessions_by_condition["plain"])
    what_ran = (
        f"bars: mean of {session_count} fresh sessions, dots: each session · "
        f"ripgrep {first_session.environment['ripgrep_version']} build + tests · {first_session.model}"
    )

    def describe_mean_change(values_by_condition: dict[str, list[float]]) -> str:
        return describe_change(
            statistics.mean(values_by_condition["plain"]), statistics.mean(values_by_condition["silence"])
        )

    token_change = describe_mean_change(tokens_by_condition)
    cost_change = describe_mean_change(cost_by_condition)
    token_subtitle = f"{token_change} tokens, {cost_change} cost"
    time_subtitle = f"{describe_mean_change(seconds_by_condition)} time"
    for theme_name, theme in (("light", LIGHT_THEME), ("dark", DARK_THEME)):
        token_chart = render_condition_comparison_chart(
            "Tokens the agent consumed",
            token_subtitle,
            tokens_by_condition,
            {
                condition: f"{format_token_count(round(statistics.mean(tokens_by_condition[condition])))} · "
                f"${statistics.mean(cost_by_condition[condition]):.3f}"
                for condition in CONDITIONS
            },
            what_ran,
            theme,
        )
        time_chart = render_condition_comparison_chart(
            "Time the agent took",
            time_subtitle,
            seconds_by_condition,
            {
                condition: f"{format_duration(statistics.mean(seconds_by_condition[condition]))} · "
                f"{statistics.mean(turns_by_condition[condition]):.1f} turns"
                for condition in CONDITIONS
            },
            what_ran,
            theme,
        )
        (assets_dir / f"benchmark-tokens-{theme_name}.svg").write_text(token_chart)
        (assets_dir / f"benchmark-time-{theme_name}.svg").write_text(time_chart)


def summarize_condition_means(sessions: list[BenchmarkSession]) -> dict[str, float]:
    """Average the measures of one condition's sessions.

    Args:
        sessions: The condition's summarized sessions.

    Returns:
        The mean of each measure, by measure name.
    """
    measure_names = (
        "input_tokens",
        "cache_creation_input_tokens",
        "cache_read_input_tokens",
        "output_tokens",
        "total_tokens",
        "cost_usd",
        "duration_seconds",
        "turn_count",
        "tool_call_count",
        "tool_output_characters",
    )
    return {
        measure_name: round(statistics.mean(getattr(session, measure_name) for session in sessions), 4)
        for measure_name in measure_names
    }


def main() -> None:
    """Summarize the benchmark's pairs of runs and draw its charts."""
    benchmark_dir, assets_dir = Path(sys.argv[1]), Path(sys.argv[2])
    ensure_no_credential_in_results(benchmark_dir)
    run_dirs = sorted(benchmark_dir.glob("run-*"), key=lambda run_dir: int(run_dir.name.removeprefix("run-")))
    sessions_by_condition = {
        condition: [summarize_benchmark_session(run_dir, condition) for run_dir in run_dirs] for condition in CONDITIONS
    }
    summary = {
        "means": {
            condition: summarize_condition_means(sessions) for condition, sessions in sessions_by_condition.items()
        },
        "sessions": {
            condition: [
                {"run": run_dir.name, **asdict(session)} for run_dir, session in zip(run_dirs, sessions, strict=True)
            ]
            for condition, sessions in sessions_by_condition.items()
        },
    }
    (benchmark_dir / "summary.json").write_text(json.dumps(summary, indent=2) + "\n")
    write_benchmark_charts(sessions_by_condition, assets_dir)
    for condition, sessions in sessions_by_condition.items():
        for run_dir, session in zip(run_dirs, sessions, strict=True):
            print(
                f"{condition:8} {run_dir.name}  {session.total_tokens:>7} tokens  ${session.cost_usd:<7} "
                f"{format_duration(session.duration_seconds)}  {session.turn_count} turns  "
                f"{session.tool_output_characters} tool output chars"
            )
        print(f"{condition:8} mean   {summary['means'][condition]}")


if __name__ == "__main__":
    main()
