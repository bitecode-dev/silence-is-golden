#!/bin/sh
# Install the released silence in a clean Windows 11 VM from PyPI and/or npm, the way a user
# would, and run the cmd.exe cases (cases.cmd) against each install.
#
# Usage: tests/windows/install-from-registries.sh pypi|npm|both [version|--local]
#   version  default: the one in pyproject.toml (it must be published)
#   --local  build this checkout's wheel and npm tarball, the files `just publish` would
#            upload, and install those instead: the check before publishing
#
# Uses sac's Windows test bench like run-on-vm.sh (SAC_REPO points to that checkout), under
# bimproc, never inside a bimq job. Unlike run-on-vm.sh it pushes no silence.cmd: the cases
# run whatever the install put on PATH (install-silence.ps1, run-cases-installed.cmd).
# Each registry's install log and cases land in var/tmp/windows-<registry>-{install,cases}.txt.
set -eu
registries=${1:?usage: install-from-registries.sh pypi|npm|both [version|--local]}
[ "$registries" != both ] || registries="pypi npm"
windows_tests_directory=$(cd "$(dirname "$0")" && pwd)
repository_root=$(cd "$windows_tests_directory/../.." && pwd)
version=${2:-$(sed -n 's/^version = "\(.*\)"$/\1/p' "$repository_root/pyproject.toml" | head -n 1)}
sac_repository=${SAC_REPO:-$HOME/Work/dev/sac/repo}
output_directory="$repository_root/var/tmp"
mkdir -p "$output_directory"
silence="$repository_root/bin/silence"

# What each registry installs in the VM: a published version, or a local package file pushed
# to C:\sac (pypi_package and npm_package: their paths on this machine, empty when published).
pypi_package="" npm_package="" pypi_install_source=$version npm_install_source=$version
if [ "$version" = --local ]; then
    package_directory="$repository_root/var/tmp/windows-packages"
    rm -rf "$package_directory"
    mkdir -p "$package_directory"
    "$silence" windows-uv-build uv build --wheel --out-dir "$package_directory"
    (cd "$repository_root" && "$silence" windows-npm-pack npm pack --pack-destination "$package_directory")
    pypi_package=$(ls "$package_directory"/*.whl)
    npm_package=$(ls "$package_directory"/*.tgz)
    pypi_install_source="C:\\sac\\$(basename "$pypi_package")"
    npm_install_source="C:\\sac\\$(basename "$npm_package")"
    version="local $(basename "$pypi_package" | cut -d- -f2)"
fi

# shellcheck disable=SC2016,SC2086  # the inner sh expands its own variables; one argument per registry
bimproc run --name silence-winvm-registries -- "$sac_repository/scripts/winvm-session" silence-registries clean -- sh -c '
    set -e
    windows_tests_directory=$1 output_directory=$2 pypi_install_source=$3 npm_install_source=$4 pypi_package=$5 npm_package=$6
    shift 6
    for file in cases.cmd count-to-ten.cmd count-slowly.cmd show-inputs.cmd run-cases-installed.cmd install-silence.ps1; do
        "$SAC_WINVM" push "$windows_tests_directory/$file" >/dev/null </dev/null
    done
    for package_file in "$pypi_package" "$npm_package"; do
        [ -z "$package_file" ] || "$SAC_WINVM" push "$package_file" >/dev/null </dev/null
    done
    for registry in "$@"; do
        rm -f "$output_directory/windows-$registry-cases.txt"
        if [ "$registry" = pypi ]; then install_source=$pypi_install_source; else install_source=$npm_install_source; fi
        if ! "$SAC_WINVM" run "powershell -NoProfile -ExecutionPolicy Bypass -File C:\\sac\\install-silence.ps1 $registry $install_source" \
            >"$output_directory/windows-$registry-install.txt" 2>&1 </dev/null; then
            continue
        fi
        "$SAC_WINVM" run "cmd /d /c C:\\sac\\run-cases-installed.cmd $registry" \
            >"$output_directory/windows-$registry-cases.txt" 2>&1 </dev/null || true
    done
' sh "$windows_tests_directory" "$output_directory" \
    "$pypi_install_source" "$npm_install_source" "$pypi_package" "$npm_package" $registries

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
