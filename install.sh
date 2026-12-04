#!/bin/sh
# Install the `silence` runner, a single POSIX sh script, without Python or Node:
#
#   curl -fsSL https://raw.githubusercontent.com/bitecode-dev/silence-is-golden/main/install.sh | sh
#
# It takes bin/silence from a released version of the npm package (the registry serves every
# release over HTTPS; no build, no dependency) and puts it in ~/.local/bin.
#
#   SILENCE_VERSION      the version to install (default: the latest release)
#   SILENCE_INSTALL_DIR  where to put `silence` (default: ~/.local/bin)
#   SILENCE_REGISTRY     the npm registry to read (default: https://registry.npmjs.org; the tests
#                        point it to a local folder)
#
# Needs curl, tar and gzip. The Claude Code plugin and the Windows runner install separately:
# see the README.
set -eu

# Everything runs from main, called on the script's last line: a download cut short by the
# network runs nothing.
main() {
    registry=${SILENCE_REGISTRY:-https://registry.npmjs.org}
    install_directory=${SILENCE_INSTALL_DIR:-$HOME/.local/bin}
    package=silence-is-golden-cli
    for required_command in curl tar gzip; do
        command -v "$required_command" >/dev/null 2>&1 || fail "needs $required_command"
    done

    version=${SILENCE_VERSION:-}
    if [ -z "$version" ]; then
        latest_release=$(curl -fsSL "$registry/$package/latest") || fail "cannot reach $registry"
        version=$(printf '%s' "$latest_release" | tr ',' '\n' | sed -n 's/^[{ ]*"version" *: *"\([^"]*\)".*/\1/p' | head -n 1)
        [ -n "$version" ] || fail "no version in $registry/$package/latest"
    fi

    download_directory=$(mktemp -d)
    trap 'rm -rf "$download_directory"' EXIT
    curl -fsSL "$registry/$package/-/$package-$version.tgz" -o "$download_directory/package.tgz" ||
        fail "cannot download $package $version from $registry"
    tar -xzf "$download_directory/package.tgz" -C "$download_directory" package/bin/silence ||
        fail "no bin/silence in $package $version"

    mkdir -p "$install_directory"
    # Replace through a rename, so a `silence` running right now keeps its file.
    cp "$download_directory/package/bin/silence" "$install_directory/.silence.new"
    chmod 755 "$install_directory/.silence.new"
    mv -f "$install_directory/.silence.new" "$install_directory/silence"
    echo "installed $("$install_directory/silence" --version) in $install_directory/silence"

    case ":$PATH:" in
        *":$install_directory:"*) ;;
        *) echo "$install_directory is not on your PATH: add it in your shell's profile (export PATH=\"$install_directory:\$PATH\")" ;;
    esac
}

fail() {
    echo "silence install: $*" >&2
    exit 1
}

main "$@"
