#!/usr/bin/env python3
"""Check what cases.cmd printed in the Windows VM: one line per failed expectation, exit 1 if any."""

import re
import sys
from pathlib import Path


def split_cases(cases_output: str) -> dict[str, str]:
    """Split the VM's output into each case's text, keyed by case name.

    Args:
        cases_output: Everything cases.cmd printed, its "=== <case>" lines included.

    Returns:
        Each case's lines after its "===" line, up to the next one.
    """
    case_text_by_name: dict[str, str] = {}
    current_case_name = "(before the first case)"
    for line in cases_output.replace("\r\n", "\n").splitlines():
        if line.startswith("=== "):
            current_case_name = line[4:].strip()
            case_text_by_name[current_case_name] = ""
        else:
            case_text_by_name[current_case_name] = case_text_by_name.get(current_case_name, "") + line + "\n"
    return case_text_by_name


# (case, regular expression its text must match), searched with re.MULTILINE.
EXPECTATIONS: list[tuple[str, str]] = [
    ("fresh-processes", r"\Aok   fresh1 \(\d+s\)\nok   fresh2 \(\d+s\)\nok   fresh3 \(\d+s\)\n--- exit 0\n"),
    ("version", r"^silence \d+\.\d+\.\d+\n--- exit 0$"),
    ("ok", r"\Aok   ok-step \(\d+s\)\n--- exit 0\n\Z"),
    ("ok-log", r"\Ahello\s*\n\Z"),
    (
        "fail-tail",
        r"\AFAIL count \(exit 7, \d+s\), full output: C:\\sac\\var\\tmp\\count\.log\n8\n9\n10\n--- exit 7\n\Z",
    ),
    ("proxy", r"\Aok   proxy \(\d+s\)\n--- exit 0\n\Z"),
    ("proxy-log", r"\Afrom-stdin\|kept\|an argument\|C:\\sac\n\Z"),
    ("separators", r"\Aok   separators"),
    ("separators-log", r"\Aa=b,c;d\s*\n\Z"),
    ("quoted-ampersand", r"\Aok   amp"),
    ("quoted-ampersand-log", r"\Aone\s*\ntwo\s*\n\Z"),
    ("progress", r"^\.\.\.  slow \d+s: [123]/3 done\s*$"),
    ("progress", r"^ok   slow \(\d+s\)\n--- exit 0\n\Z"),
    (
        "verbose",
        r"\A1\n2\n3\n4\n5\n6\n7\n8\n9\n10\nFAIL stream \(exit 3, \d+s\), full output: \S+stream\.log\n--- exit 3\n\Z",
    ),
    ("rotation", r"\Aagain\.1\.log\nagain\.2\.log\nagain\.log\nrun 3\s*\n\Z"),
    ("show-config", r"^every     = 5   \(C:\\sac\\\.silence\.toml\)$"),
    ("show-config", r"^keep      = 3   \(env SILENCE_KEEP\)$"),
    ("show-config", r"^tail      = 4   \(option --tail\)$"),
    ("show-config", r"^max_size  = 1K   \(C:\\sac\\\.silence\.toml\)$"),
    ("max-size", r"\Abig\.log\n\Z"),
    ("usage-unknown-option", r"unknown option --frobnicate[\s\S]*--- exit 2$"),
    ("usage-bad-number", r"tail must be a whole number[\s\S]*--- exit 2$"),
    ("usage-no-command", r"a label and a command are needed[\s\S]*--- exit 2$"),
    # cmd /c exits 1 for an unknown command, and says so in the log's tail.
    (
        "missing-program",
        r"\AFAIL missing \(exit 1, \d+s\)[\s\S]*'no-such-program-anywhere' is not recognized[\s\S]*--- exit 1\n\Z",
    ),
    ("label-with-slash", r"\Aweb-unit-tests\.log\n\Z"),
    ("fast", r"\Aok   fast \(\d+s\)\n--- exit 0\n\Z"),
    ("help", r"\Ausage: silence \[options\] <label> <command> \[args\.\.\.\][\s\S]*--- exit 0\n\Z"),
    ("end", r"\A\Z"),
]


def main() -> int:
    """Check the output file named on the command line against every expectation.

    Returns:
        0 when every expectation holds, 1 otherwise.
    """
    case_text_by_name = split_cases(Path(sys.argv[1]).read_text(errors="replace"))
    failures = [
        f"{case_name}: no match for {pattern!r} in {case_text_by_name.get(case_name)!r}"
        for case_name, pattern in EXPECTATIONS
        if re.search(pattern, case_text_by_name.get(case_name, "<missing>"), re.MULTILINE) is None
    ]
    for failure in failures:
        print(f"FAIL {failure}")
    print(f"{len(EXPECTATIONS) - len(failures)}/{len(EXPECTATIONS)} Windows expectations hold")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
