silence := justfile_directory() / "bin/silence"

# Cheap tier: format, lint and type checks of the whole codebase, seconds.
quick:
    @{{silence}} uv-sync uv sync --frozen
    @{{silence}} bun-install bun install --frozen-lockfile
    @{{silence}} shellcheck sh -c "shellcheck bin/silence plugin/hooks/*.sh"
    @{{silence}} ruff-format uv run ruff format --check .
    @{{silence}} ruff uv run ruff check .
    @{{silence}} tsc bun run build
    @{{silence}} oxlint bunx oxlint --deny-warnings npm
    @{{silence}} plugin claude plugin validate .

# Tests: the sh runner under every shell found here, the hook, the npm launcher.
test *args:
    @{{silence}} pytest uv run pytest {{args}}

# Full tier, once per tree. `just gate --force` reruns a tree that passed.
gate *flags:
    #!/usr/bin/env bash
    set -euo pipefail
    tree=$(git rev-parse 'HEAD^{tree}')
    stamp="$(git rev-parse --git-common-dir)/gate/$tree"
    if [[ -f "$stamp" && "{{flags}}" != *--force* ]]; then
        echo "gate: tree ${tree:0:10} already passed $(date -r "$stamp" '+%F %T')"; exit 0
    fi
    [[ -z "$(git status --porcelain)" ]] || { echo "gate: commit first, it checks a committed tree"; exit 1; }
    bimq run -- sh -c 'just quick && just test'
    mkdir -p "$(dirname "$stamp")" && touch "$stamp"

# The cmd.exe runner on a real Windows 11 VM (opt-in, minutes): see tests/windows/README.md.
windows-test:
    bimq vm use sac-winvm --label 'silence.cmd cases' -- tests/windows/run-on-vm.sh

# Install the git hooks (pre-commit, commit-msg, pre-push).
hooks:
    prek install
