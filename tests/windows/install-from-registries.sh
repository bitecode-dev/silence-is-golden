#!/bin/sh
# Install the released silence in a clean Windows 11 VM from PyPI and/or npm, the way a user
# would, and run the cmd.exe cases (cases.cmd) against each install.
#
# Usage: tests/windows/install-from-registries.sh pypi|npm|both [version]
#   version  default: the one in pyproject.toml (it must be published)
#
# Uses sac's Windows test bench like run-on-vm.sh (SAC_REPO points to that checkout), under
# bimproc, never inside a bimq job. Unlike run-on-vm.sh it pushes no silence.cmd: the cases
# run whatever the install put on PATH (install-silence.ps1, run-cases-installed.cmd).
# Each registry's install log and cases land in var/tmp/windows-<registry>-{install,cases}.txt.
set -eu
registries=${1:?usage: install-from-registries.sh pypi|npm|both [version]}
[ "$registries" != both ] || registries="pypi npm"
windows_tests_directory=$(cd "$(dirname "$0")" && pwd)
repository_root=$(cd "$windows_tests_directory/../.." && pwd)
version=${2:-$(sed -n 's/^version = "\(.*\)"$/\1/p' "$repository_root/pyproject.toml" | head -n 1)}
sac_repository=${SAC_REPO:-$HOME/Work/dev/sac/repo}
output_directory="$repository_root/var/tmp"
mkdir -p "$output_directory"

# shellcheck disable=SC2016,SC2086  # the inner sh expands its own variables; one argument per registry
bimproc run --name silence-winvm-registries -- "$sac_repository/scripts/winvm-session" silence-registries clean -- sh -c '
    set -e
    windows_tests_directory=$1 version=$2 output_directory=$3
    shift 3
    for file in cases.cmd count-to-ten.cmd count-slowly.cmd show-inputs.cmd run-cases-installed.cmd install-silence.ps1; do
        "$SAC_WINVM" push "$windows_tests_directory/$file" >/dev/null </dev/null
    done
    for registry in "$@"; do
        rm -f "$output_directory/windows-$registry-cases.txt"
        if ! "$SAC_WINVM" run "powershell -NoProfile -ExecutionPolicy Bypass -File C:\\sac\\install-silence.ps1 $registry $version" \
            >"$output_directory/windows-$registry-install.txt" 2>&1 </dev/null; then
            continue
        fi
        "$SAC_WINVM" run "cmd /d /c C:\\sac\\run-cases-installed.cmd $registry" \
            >"$output_directory/windows-$registry-cases.txt" 2>&1 </dev/null || true
    done
' sh "$windows_tests_directory" "$version" "$output_directory" $registries

failed_registries=""
for registry in $registries; do
    cases_output="$output_directory/windows-$registry-cases.txt"
    if [ ! -f "$cases_output" ]; then
        printf '== %s %s: the install failed\n' "$registry" "$version"
        failed_registries="$failed_registries $registry"
        echo "   install log: $output_directory/windows-$registry-install.txt"
        continue
    fi
    found_line=$(grep -m 1 '^found ' "$cases_output" | tr -d '\r' || true)
    printf '== %s %s: %s\n' "$registry" "$version" "${found_line:-no cases output}"
    if grep -q '^not the ' "$cases_output" || ! python3 "$windows_tests_directory/check_cases.py" "$cases_output"; then
        failed_registries="$failed_registries $registry"
        echo "   install log: $output_directory/windows-$registry-install.txt"
    fi
done
[ -z "$failed_registries" ] || { echo "failed:$failed_registries" >&2; exit 1; }
