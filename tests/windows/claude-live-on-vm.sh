#!/bin/sh
# A live check, in a clean Windows 11 VM, that a real Claude Code session installed as the
# README says runs its tests through silence. Needs a person: Claude Code's login.
#
# Usage: tests/windows/claude-live-on-vm.sh
#
# 1. Sets up the desktop user (live-setup.ps1): runners from this checkout's package, Git for
#    Windows, uv, Claude Code, the plugin, a small Python project with tests (~\demo).
# 2. Opens a window running `claude` on the VM desktop, shares the desktop on
#    127.0.0.1:$LIVE_VNC_PORT (default 5917) and opens it in Remmina, and asks the person, in
#    the bimagent hub, to log in there. Waits up to 45 minutes for the login.
# 3. Runs `claude -p "Run this project's test suite..."` in ~\demo over SSH as that user,
#    pulls its stream-json transcript, and checks the commands it ran: the tests went through
#    silence. Then removes the login from the VM.
#
# Sessions, bimproc and the VM bench as in agents-on-vm.sh. Output: var/tmp/windows-live.txt
# (setup and checks) and var/tmp/windows-live-claude.jsonl (the session's transcript).
set -eu
windows_tests_directory=$(cd "$(dirname "$0")" && pwd)
repository_root=$(cd "$windows_tests_directory/../.." && pwd)
sac_repository=${SAC_REPO:-$HOME/Work/dev/sac/repo}
winvm_directory=${WINVM_DIRECTORY:-$HOME/Work/dev/sac/research/experiments/winvm}
vnc_port=${LIVE_VNC_PORT:-5917}
silence="$repository_root/bin/silence"
version=$(sed -n 's/^version = "\(.*\)"$/\1/p' "$repository_root/pyproject.toml" | head -n 1)
package_directory="$repository_root/var/tmp/windows-live-package"
live_output="$repository_root/var/tmp/windows-live.txt"
transcript="$repository_root/var/tmp/windows-live-claude.jsonl"

rm -rf "$package_directory" "$transcript"
mkdir -p "$package_directory"
(cd "$repository_root" && "$silence" windows-npm-pack npm pack --pack-destination "$package_directory")
mv "$package_directory"/*.tgz "$package_directory/package.tgz"
printf '{"name": "silence-is-golden-cli", "version": "%s"}\n' "$version" >"$package_directory/latest.json"

# shellcheck disable=SC2016  # expanded by the inner sh, inside the VM session
bimproc run --name silence-winvm-live -- "$sac_repository/scripts/winvm-session" silence-live clean -- sh -c '
    windows_tests_directory=$1 package_directory=$2 repository_root=$3 version=$4 live_output=$5
    transcript=$6 winvm_directory=$7 vnc_port=$8
    for file in "$repository_root/install.ps1" "$windows_tests_directory/live-setup.ps1" "$package_directory"/*; do
        "$SAC_WINVM" push "$file" >/dev/null </dev/null
    done
    {
        echo "=== setup"
        "$SAC_WINVM" run --user user --ssh "powershell -NoProfile -ExecutionPolicy Bypass -File C:\\sac\\live-setup.ps1 $version" 2>&1 </dev/null
    } >"$live_output"

    echo "=== login" >>"$live_output"
    "$SAC_WINVM" run --user user --timeout 60 "Start-Process powershell -ArgumentList \"-NoExit\", \"-Command\", \"& \$env:USERPROFILE\\.local\\bin\\claude.exe\"" >>"$live_output" 2>&1 </dev/null || true
    socat "TCP-LISTEN:$vnc_port,bind=127.0.0.1,reuseaddr,fork" "UNIX-CONNECT:$winvm_directory/run/vnc.sock" &
    desktop_bridge_pid=$!
    (remmina -c "vnc://127.0.0.1:$vnc_port" >/dev/null 2>&1 &)
    bimagent todo add "Log in to Claude Code in the Windows VM (Remmina window, or vnc://127.0.0.1:$vnc_port)" --for user \
        --details "A PowerShell window on the VM desktop runs claude: follow its login (the browser opens inside the VM). Close Remmina when it says you are logged in; the test goes on by itself (it waits up to 45 minutes) and removes the login at the end." >/dev/null 2>&1 || true
    waited_seconds=0
    until "$SAC_WINVM" run "if (Test-Path C:\\Users\\sacuser\\.claude\\.credentials.json) { exit 0 } else { exit 1 }" >/dev/null 2>&1 </dev/null; do
        if [ "$waited_seconds" -ge 2700 ]; then
            echo "no login after 45 minutes" >>"$live_output"
            kill "$desktop_bridge_pid" 2>/dev/null
            exit 1
        fi
        sleep 10
        waited_seconds=$((waited_seconds + 10))
    done
    echo "logged in after ${waited_seconds}s" >>"$live_output"
    kill "$desktop_bridge_pid" 2>/dev/null

    echo "=== session" >>"$live_output"
    "$SAC_WINVM" run --user user --ssh "cd \$env:USERPROFILE\\demo; & \$env:USERPROFILE\\.local\\bin\\claude.exe -p \"Run this project'"'"'s test suite and tell me whether it passes.\" --output-format stream-json --verbose --allowedTools Bash | Set-Content -Encoding utf8 \$env:USERPROFILE\\claude-live.jsonl" >>"$live_output" 2>&1 </dev/null || true
    "$SAC_WINVM" pull "C:/Users/sacuser/claude-live.jsonl" "$transcript" >>"$live_output" 2>&1 </dev/null || true
    echo "=== logout" >>"$live_output"
    "$SAC_WINVM" run "Remove-Item C:\\Users\\sacuser\\.claude\\.credentials.json -Force; Test-Path C:\\Users\\sacuser\\.claude\\.credentials.json" >>"$live_output" 2>&1 </dev/null || true
' sh "$windows_tests_directory" "$package_directory" "$repository_root" "$version" "$live_output" \
    "$transcript" "$winvm_directory" "$vnc_port"

grep '^step ' "$live_output" | tr -d '\r'
[ -s "$transcript" ] || { echo "FAIL no session transcript: $live_output" >&2; exit 1; }
python3 "$windows_tests_directory/check_live_transcript.py" "$transcript"
