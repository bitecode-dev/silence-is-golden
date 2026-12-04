#!/bin/sh
# Publish the current version to PyPI and/or npm (`just publish`, `just publish-pypi`,
# `just publish-npm`).
#
# Usage: scripts/publish.sh pypi|npm|all [--dry-run]
#
# It publishes only a clean checkout of the commit origin/main points to, built fresh. A version
# already on a registry is skipped there, so rerunning after a failure finishes the job.
#
# The tokens come from the desktop keyring, never from a file or the command line:
#   PyPI  service https://upload.pypi.org/legacy/  user __token__   (an API token, pypi-...)
#   npm   service https://registry.npmjs.org/      user npm         (an access token, npm_...)
# Save one with `keyring set <service> <user>` (it asks, input hidden). npm also asks for the
# account's one-time code right before the upload, in the terminal or in a window: leave it
# empty when the token bypasses two-factor authentication.
# --dry-run builds and checks everything but uploads nothing (and asks for no code).
set -eu

target=${1:?usage: scripts/publish.sh pypi|npm|all [--dry-run]}
dry_run_option=""
[ "${2:-}" != "--dry-run" ] || dry_run_option="--dry-run"
cd "$(dirname "$0")/.."
silence=bin/silence

fail() {
    echo "publish: $*" >&2
    exit 1
}

python_package=$(sed -n 's/^name = "\(.*\)"$/\1/p' pyproject.toml | head -n 1)
python_version=$(sed -n 's/^version = "\(.*\)"$/\1/p' pyproject.toml | head -n 1)
npm_package=$(node -p 'require("./package.json").name')
npm_version=$(node -p 'require("./package.json").version')
[ "$python_version" = "$npm_version" ] || fail "pyproject.toml says $python_version, package.json $npm_version"
version=$python_version

[ -z "$(git status --porcelain)" ] || fail "commit first: it publishes a committed tree"
git fetch --quiet --no-prune --no-prune-tags origin main
[ "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" ] ||
    fail "HEAD is not origin/main: publish what GitHub has (push, or check out main)"

# Read the token stored for one registry, or stop and say how to store it.
read_keyring_token() {
    keyring get "$1" "$2" 2>/dev/null || fail "no token in the keyring for $1 (user $2): keyring set $1 $2"
}

# Ask for the npm account's one-time code: in the terminal when there is one, else a window.
# Prints nothing when left empty (a token that bypasses two-factor authentication needs none).
read_npm_one_time_code() {
    if [ -t 0 ]; then
        printf 'npm one-time code (2FA) for %s %s, empty if the token bypasses 2FA: ' "$npm_package" "$version" >&2
        IFS= read -r one_time_code
    else
        one_time_code=$(zenity --entry --title="npm publish $npm_package $version" \
            --text="One-time code from your authenticator (empty if the token bypasses 2FA):" 2>/dev/null) ||
            fail "cancelled, nothing published"
    fi
    case $one_time_code in
        "" | [0-9][0-9][0-9][0-9][0-9][0-9]) printf '%s' "$one_time_code" ;;
        *) fail "a one-time code is 6 digits" ;;
    esac
}

publish_to_pypi() {
    if curl --fail --silent --output /dev/null "https://pypi.org/pypi/$python_package/$version/json"; then
        echo "skip pypi $python_package $version: already published"
        return
    fi
    rm -rf dist
    "$silence" uv-build uv build
    UV_PUBLISH_TOKEN=$(read_keyring_token https://upload.pypi.org/legacy/ __token__)
    export UV_PUBLISH_TOKEN
    "$silence" uv-publish uv publish $dry_run_option
    unset UV_PUBLISH_TOKEN
    [ -n "$dry_run_option" ] || echo "published pypi $python_package $version: https://pypi.org/project/$python_package/$version/"
}

publish_to_npm() {
    if [ "$(npm view "$npm_package@$version" version 2>/dev/null)" = "$version" ]; then
        echo "skip npm $npm_package $version: already published"
        return
    fi
    NPM_TOKEN=$(read_keyring_token https://registry.npmjs.org/ npm)
    export NPM_TOKEN
    # npm reads the token from this variable: the file holds the variable's name, not the token.
    npm_config_file=$(mktemp)
    trap 'rm -f "$npm_config_file"' EXIT
    # shellcheck disable=SC2016  # ${NPM_TOKEN} is for npm to expand, not the shell
    printf '//registry.npmjs.org/:_authToken=${NPM_TOKEN}\n' >"$npm_config_file"
    if [ -n "$dry_run_option" ]; then
        "$silence" npm-publish npm publish --userconfig "$npm_config_file" --access public --dry-run
    else
        one_time_code=$(read_npm_one_time_code)
        set -- --userconfig "$npm_config_file" --access public
        [ -z "$one_time_code" ] || set -- "$@" --otp "$one_time_code"
        "$silence" npm-publish npm publish "$@"
        echo "published npm $npm_package $version: https://www.npmjs.com/package/$npm_package"
    fi
    unset NPM_TOKEN
}

case $target in
    pypi) publish_to_pypi ;;
    npm) publish_to_npm ;;
    all)
        publish_to_pypi
        publish_to_npm
        ;;
    *) fail "unknown target '$target' (pypi, npm or all)" ;;
esac
