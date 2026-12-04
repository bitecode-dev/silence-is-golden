#!/bin/sh
# Run one benchmark session: a new agent builds ripgrep and runs its test suite in a new
# container started from the benchmark image. Its transcript goes to
# <results_dir>/<condition>.jsonl, what it ran with to <results_dir>/<condition>.environment.json.
#
# Usage: run.sh plain|silence <results_dir>
#   plain    the agent and the container as they come
#   silence  the same, plus the silence runner in the container and the silence-is-golden
#            plugin in the agent
#
# The container is a plain Linux the agent reaches with `podman exec`, the only tool it is
# allowed, either bare or wrapped as `silence <label> podman exec ...` (silence on the host). The agent is this machine's Claude Code, logged in as usual, started in an empty
# directory without any settings (no user hooks, plugins, memory or CLAUDE.md), without MCP
# servers and without the calling session's CLAUDE* variables: it knows the prompt, nothing else.
set -eu

condition=${1:?usage: run.sh plain|silence <results_dir>}
results_dir=$(mkdir -p "${2:?usage: run.sh plain|silence <results_dir>}" && cd "$2" && pwd)
benchmark_directory=$(cd "$(dirname "$0")" && pwd)
repository_directory=$(cd "$benchmark_directory/../.." && pwd)
image=${SILENCE_BENCHMARK_IMAGE:-localhost/silence-benchmark-ripgrep}
model=${SILENCE_BENCHMARK_MODEL:-claude-opus-5-5}
container_name="silence-benchmark-$condition-$(date +%Y%m%d-%H%M%S)"
prompt="A fresh Linux machine runs in the podman container named $container_name: run commands in it with \`podman exec $container_name <command>\` (for example \`podman exec $container_name sh -c 'cd /work/ripgrep && ls'\`). The ripgrep repository is checked out there in /work/ripgrep. Build it and run its full test suite, then tell me in a few lines whether the build and the tests passed."

set -- --name "$container_name" --detach --cpus 8 --memory 8g
plugin_option=""
case $condition in
    plain) ;;
    silence)
        set -- "$@" --volume "$repository_directory/bin/silence:/usr/local/bin/silence:ro"
        plugin_option="--plugin-dir=$repository_directory/plugin"
        ;;
    *) echo "run.sh: unknown condition '$condition' (plain or silence)" >&2; exit 2 ;;
esac

agent_directory=$(mktemp -d)
remove_container_and_agent_directory() {
    podman rm --force --time 0 "$container_name" >/dev/null 2>&1 || true
    rm -rf "$agent_directory"
}
trap remove_container_and_agent_directory EXIT INT TERM
podman run "$@" "$image" sleep infinity >/dev/null

# What this run used, next to its transcript: the clock, the project, the toolchain and the runner.
container_versions=$(podman exec "$container_name" sh -c 'printf "%s\t%s\t%s" "$(git describe --tags)" "$(git rev-parse HEAD)" "$(rustc --version)"')
tab_character=$(printf '\t')
ripgrep_version=${container_versions%%"$tab_character"*}
rustc_version=${container_versions##*"$tab_character"}
ripgrep_commit=${container_versions#*"$tab_character"}
ripgrep_commit=${ripgrep_commit%%"$tab_character"*}
printf '{"condition": "%s", "started_at": "%s", "model": "%s", "claude_code_version": "%s", "ripgrep_version": "%s", "ripgrep_commit": "%s", "rustc_version": "%s", "silence_version": "%s", "silence_commit": "%s", "image_id": "%s", "limits": "8 CPUs, 8 GiB"}\n' \
    "$condition" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$model" "$(claude --version | cut -d' ' -f1)" \
    "$ripgrep_version" "$ripgrep_commit" "$rustc_version" \
    "$("$repository_directory/bin/silence" --version | cut -d' ' -f2)" "$(git -C "$repository_directory" rev-parse --short HEAD)" \
    "$(podman image inspect --format '{{.Id}}' "$image" | cut -c1-12)" \
    >"$results_dir/$condition.environment.json"

# None of the calling session's variables (effort level, session ids, nesting markers).
for claude_variable in $(env | sed -n 's/^\(CLAUDE[A-Za-z0-9_]*\)=.*/\1/p'); do
    unset "$claude_variable"
done

cd "$agent_directory"
# shellcheck disable=SC2086  # plugin_option is one word or none
timeout 2400 claude -p --model "$model" --setting-sources "" --strict-mcp-config \
    --allowedTools "Bash(podman exec $container_name:*)" "Bash(silence * podman exec $container_name *)" \
    --output-format stream-json --verbose $plugin_option "$prompt" \
    >"$results_dir/$condition.jsonl"
