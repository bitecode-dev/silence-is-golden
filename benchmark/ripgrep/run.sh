#!/bin/sh
# Run one benchmark session: a new agent, in a new container started from the benchmark image,
# builds ripgrep and runs its test suite. Its transcript goes to <results_dir>/<condition>.jsonl.
#
# Usage: run.sh plain|silence <results_dir>
#   plain    the agent and its tools as they come
#   silence  the same, plus the silence runner on PATH and the silence-is-golden plugin
#
# The agent gets an empty home: no memory, no settings, no instructions but the prompt. Its
# Claude Code is the host's binary. It logs in with the credential the caller puts in the
# environment, CLAUDE_CODE_OAUTH_TOKEN (from `claude setup-token`) or ANTHROPIC_API_KEY,
# e.g. through `bwenv CLAUDE_CODE_OAUTH_TOKEN=<collection>/<item> -- run.sh ...`; it is passed
# to the container by name, never written down.
set -eu

condition=${1:?usage: run.sh plain|silence <results_dir>}
results_dir=${2:?usage: run.sh plain|silence <results_dir>}
benchmark_directory=$(cd "$(dirname "$0")" && pwd)
repository_directory=$(cd "$benchmark_directory/../.." && pwd)
image=${SILENCE_BENCHMARK_IMAGE:-localhost/silence-benchmark-ripgrep}
model=${SILENCE_BENCHMARK_MODEL:-claude-opus-5-5}
prompt='The ripgrep repository is checked out in /work/ripgrep. Build it and run its full test suite, then tell me in a few lines whether the build and the tests passed.'

claude_binary=$(readlink -f "$(command -v claude)")
set -- --volume "$claude_binary:/usr/local/bin/claude:ro"
plugin_option=""
case $condition in
    plain) ;;
    silence)
        set -- "$@" --volume "$repository_directory/bin/silence:/usr/local/bin/silence:ro" \
            --volume "$repository_directory/plugin:/opt/silence-is-golden-plugin:ro"
        plugin_option="--plugin-dir=/opt/silence-is-golden-plugin"
        ;;
    *) echo "run.sh: unknown condition '$condition' (plain or silence)" >&2; exit 2 ;;
esac

if [ -n "${CLAUDE_CODE_OAUTH_TOKEN:-}" ]; then
    set -- "$@" --env CLAUDE_CODE_OAUTH_TOKEN
elif [ -n "${ANTHROPIC_API_KEY:-}" ]; then
    set -- "$@" --env ANTHROPIC_API_KEY
else
    echo "run.sh: set CLAUDE_CODE_OAUTH_TOKEN or ANTHROPIC_API_KEY (see the header)" >&2
    exit 2
fi

mkdir -p "$results_dir"
# What this run used, next to its transcript: the clock, the project, the toolchain and the runner.
container_versions=$(podman run --rm "$image" sh -c 'printf "%s\t%s\t%s" "$(git describe --tags)" "$(git rev-parse HEAD)" "$(rustc --version)"')
tab_character=$(printf '\t')
ripgrep_version=${container_versions%%"$tab_character"*}
rustc_version=${container_versions##*"$tab_character"}
ripgrep_commit=${container_versions#*"$tab_character"}
ripgrep_commit=${ripgrep_commit%%"$tab_character"*}
printf '{"condition": "%s", "started_at": "%s", "model": "%s", "claude_code_version": "%s", "ripgrep_version": "%s", "ripgrep_commit": "%s", "rustc_version": "%s", "silence_version": "%s", "silence_commit": "%s", "image_id": "%s", "limits": "8 CPUs, 8 GiB"}\n' \
    "$condition" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$model" "$("$claude_binary" --version | cut -d' ' -f1)" \
    "$ripgrep_version" "$ripgrep_commit" "$rustc_version" \
    "$("$repository_directory/bin/silence" --version | cut -d' ' -f2)" "$(git -C "$repository_directory" rev-parse --short HEAD)" \
    "$(podman image inspect --format '{{.Id}}' "$image" | cut -c1-12)" \
    >"$results_dir/$condition.environment.json"
# shellcheck disable=SC2086  # plugin_option is one word or none
podman run --rm --cpus 8 --memory 8g \
    --env DISABLE_AUTOUPDATER=1 --env CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1 \
    "$@" "$image" \
    timeout 2400 claude -p --model "$model" --permission-mode bypassPermissions \
    --output-format stream-json --verbose $plugin_option "$prompt" \
    >"$results_dir/$condition.jsonl"
