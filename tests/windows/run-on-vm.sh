#!/bin/sh
# Run the cmd.exe runner's cases (cases.cmd) in a Windows 11 VM and check what they print.
#
# Uses sac's Windows test bench (its scripts/winvm-session: reset to the clean snapshot,
# boot, run, shut down, under the machine's VM lease); SAC_REPO points to that checkout.
# Runs under bimproc, never inside a bimq job (a VM inside a job inherits its memory cap).
# The cases' output lands in var/tmp/windows-cases.txt.
set -eu
windows_tests_directory=$(cd "$(dirname "$0")" && pwd)
repository_root=$(cd "$windows_tests_directory/../.." && pwd)
sac_repository=${SAC_REPO:-$HOME/Work/dev/sac/repo}
mkdir -p "$repository_root/var/tmp"
cases_output="$repository_root/var/tmp/windows-cases.txt"

# shellcheck disable=SC2016  # expanded by the inner sh, inside the VM session
bimproc run --name silence-winvm -- "$sac_repository/scripts/winvm-session" silence-cmd clean -- sh -c '
    set -e
    for file in "$1/bin/silence.cmd" "$2"/*.cmd; do "$SAC_WINVM" push "$file" >/dev/null; done
    "$SAC_WINVM" run "cmd /d /c C:\\sac\\cases.cmd" >"$3" 2>&1 || true
' sh "$repository_root" "$windows_tests_directory" "$cases_output"
python3 "$windows_tests_directory/check_cases.py" "$cases_output"
