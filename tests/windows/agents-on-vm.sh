#!/bin/sh
# Check, in a clean Windows 11 VM, what a Claude Code user gets from the README:
# install.ps1 and install.cmd (from this checkout's npm package; install.cmd with LF line
# endings, as GitHub serves it raw), silence from cmd.exe and from Git Bash,
# Claude Code with the plugin, and the plugin's hook refusing a bare test suite and letting a
# wrapped one through (fed a tool call as Claude Code sends it, run by Git Bash's sh).
#
# Usage: tests/windows/agents-on-vm.sh
#
# Uses sac's Windows test bench like run-on-vm.sh (SAC_REPO points to that checkout), under
# bimproc, never inside a bimq job. The VM reaches GitHub (Git for Windows, the plugin's
# marketplace) and claude.ai (Claude Code's installer). Output: var/tmp/windows-agents.txt.
set -eu
windows_tests_directory=$(cd "$(dirname "$0")" && pwd)
repository_root=$(cd "$windows_tests_directory/../.." && pwd)
sac_repository=${SAC_REPO:-$HOME/Work/dev/sac/repo}
silence="$repository_root/bin/silence"
version=$(sed -n 's/^version = "\(.*\)"$/\1/p' "$repository_root/pyproject.toml" | head -n 1)
package_directory="$repository_root/var/tmp/windows-agent-package"
agents_output="$repository_root/var/tmp/windows-agents.txt"

rm -rf "$package_directory"
mkdir -p "$package_directory"
(cd "$repository_root" && "$silence" windows-npm-pack npm pack --pack-destination "$package_directory")
mv "$package_directory"/*.tgz "$package_directory/package.tgz"
printf '{"name": "silence-is-golden-cli", "version": "%s"}\n' "$version" >"$package_directory/latest.json"

# A tool call as Claude Code sends it to a PreToolUse hook.
write_tool_call() {
    printf '{"session_id": "vm", "cwd": "C:/sac", "hook_event_name": "PreToolUse", "tool_name": "Bash", "tool_input": {"command": "%s"}}\n' "$2" >"$package_directory/$1"
}
# install.cmd as raw.githubusercontent.com serves it: the repository's LF line endings.
tr -d '\r' <"$repository_root/install.cmd" >"$package_directory/install-lf.cmd"
write_tool_call bare-tool-call.json "uv run pytest"
write_tool_call wrapped-tool-call.json "silence pytest uv run pytest"

# shellcheck disable=SC2016  # expanded by the inner sh, inside the VM session
bimproc run --name silence-winvm-agents -- "$sac_repository/scripts/winvm-session" silence-agents clean -- sh -c '
    windows_tests_directory=$1 package_directory=$2 repository_root=$3 version=$4 agents_output=$5
    for file in "$repository_root/install.ps1" "$windows_tests_directory/agent-setup.ps1" "$windows_tests_directory/hook-check.sh" "$package_directory"/*; do
        "$SAC_WINVM" push "$file" >/dev/null </dev/null
    done
    {
        echo "=== setup"
        "$SAC_WINVM" run "powershell -NoProfile -ExecutionPolicy Bypass -File C:\\sac\\agent-setup.ps1 $version" 2>&1 </dev/null
        # A new SSH session: the PATH the installers wrote for the user applies from here on.
        echo "=== install-cmd"
        "$SAC_WINVM" run "cmd /d /c \"set SILENCE_REGISTRY=file:///C:/sac/registry&& set SILENCE_INSTALL_DIR=C:\\sac\\via-cmd&& C:\\sac\\install-lf.cmd\"; cmd /d /c C:\\sac\\via-cmd\\silence.cmd probe-cmd-install cmd /c echo hi; [Environment]::GetEnvironmentVariable(\"Path\", \"User\") -split \";\" | Select-String -SimpleMatch via-cmd" 2>&1 </dev/null
        echo "=== cmd"
        "$SAC_WINVM" run "cmd /d /c \"cd /d C:\\sac && silence.cmd --version && silence.cmd from-cmd cmd /c echo hi\"" 2>&1 </dev/null
        echo "=== git-bash"
        "$SAC_WINVM" run "C:\\git\\bin\\bash.exe -lc \"cd /c/sac && silence --version && silence from-bash echo hi; git init -q /c/sac/project && cd /c/sac/project && silence fails false\"" 2>&1 </dev/null
        for tool_call in bare wrapped; do
            echo "=== hook-$tool_call"
            "$SAC_WINVM" run "C:\\git\\bin\\bash.exe -l /c/sac/hook-check.sh $tool_call" 2>&1 </dev/null
        done
    } >"$agents_output"
' sh "$windows_tests_directory" "$package_directory" "$repository_root" "$version" "$agents_output"

# What each part of the output must show: (part, extended regular expression).
failed_checks=0
check_part() {
    part_text=$(awk -v part="=== $1" '$0 == part { inside = 1; next } /^=== / { inside = 0 } inside' "$agents_output" | tr -d '\r')
    if printf '%s\n' "$part_text" | grep -Eq "$2"; then
        echo "ok   windows $1"
    else
        echo "FAIL windows $1: no match for /$2/"
        printf '%s\n' "$part_text" | tail -n 8 | sed 's/^/     /'
        failed_checks=$((failed_checks + 1))
    fi
}
check_part setup "^step install-ps1: ok"
check_part setup "^step git: ok"
check_part setup "^step claude: ok"
check_part setup "^step plugin: ok"
check_part install-cmd "^installed silence $version in C:.sac.via-cmd"
check_part install-cmd "^ok   probe-cmd-install"
check_part install-cmd "^C:.sac.via-cmd$"
check_part cmd "^silence $version"
check_part cmd "^ok   from-cmd"
check_part git-bash "^silence $version"
check_part git-bash "^ok   from-bash"
check_part git-bash "^FAIL fails \(exit 3, [0-9]+s\), full output: C:/sac/project/var/tmp/fails.log$"
check_part hook-bare "silence pytest uv run pytest"
check_part hook-bare "^exit 2$"
check_part hook-wrapped "^exit 0$"
[ "$failed_checks" -eq 0 ] || { echo "full output: $agents_output" >&2; exit 1; }
