#!/bin/sh
# PreToolUse hook (Bash tool): refuse a noisy command (tests, linters, type checkers,
# builds, installs) that does not go through `silence`, and say how to run it instead.
#
# Reads the hook's JSON on stdin. Exit 0: allowed. Exit 2: refused, the reason on stderr
# goes back to the agent. Fails open (exit 0) when no runner is installed, when
# SILENCE_ENFORCE=0, or when `enforce = false` is in a settings file.
# Settings (docs/agents.md): enforce, enforce_extra (an extended regex of more commands to
# refuse), enforce_except (an extended regex of commands to let through), read from
# ~/.config/silence/config.toml then <project>/.silence.toml.
set -u

hook_input=$(cat)

# Print the JSON string value of the first "<key>": "..." in the hook input, unescaped.
read_json_string() {
    printf '%s' "$hook_input" | awk -v wanted_key="$1" '
        { json = json (NR > 1 ? "\n" : "") $0 }
        END {
            key_pattern = "\"" wanted_key "\"[ \t\r\n]*:[ \t\r\n]*\""
            text = json
            while (match(text, key_pattern)) {
                # A key, not an escaped quote inside some other string.
                if (RSTART > 1 && substr(text, RSTART - 1, 1) == "\\") {
                    text = substr(text, RSTART + RLENGTH)
                    continue
                }
                rest = substr(text, RSTART + RLENGTH)
                value = ""
                for (position = 1; position <= length(rest); position++) {
                    character = substr(rest, position, 1)
                    if (character == "\"") break
                    if (character == "\\") {
                        position++
                        escaped = substr(rest, position, 1)
                        if (escaped == "n") value = value "\n"
                        else if (escaped == "t") value = value "\t"
                        else if (escaped == "r") value = value "\r"
                        else if (escaped == "u") { value = value "?"; position += 4 }
                        else value = value escaped
                        continue
                    }
                    value = value character
                }
                printf "%s", value
                exit
            }
        }'
}

# Print the value of `<key> = value` from a settings file, quotes removed (last one wins).
read_setting() {
    [ -f "$2" ] || return 0
    sed -n "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*//p" "$2" | tail -n 1 |
        sed -e 's/[[:space:]]*$//' -e "s/^'\\(.*\\)'\$/\\1/" -e 's/^"\(.*\)"$/\1/' -e 's/\\\\/\\/g'
}

command_text=$(read_json_string command)
[ -n "$command_text" ] || exit 0
working_directory=$(read_json_string cwd)
[ -n "$working_directory" ] || working_directory=${CLAUDE_PROJECT_DIR:-$(pwd)}

case ${SILENCE_ENFORCE:-} in
    0 | false | no | off) exit 0 ;;
esac
project_top=$(git -C "$working_directory" rev-parse --show-toplevel 2>/dev/null) || project_top=$working_directory
user_settings_file="${XDG_CONFIG_HOME:-${HOME:-.}/.config}/silence/config.toml"
project_settings_file="$project_top/.silence.toml"
is_enforced=true
extra_pattern=""
except_pattern=""
for settings_file in "$user_settings_file" "$project_settings_file"; do
    setting_value=$(read_setting enforce "$settings_file")
    [ -z "$setting_value" ] || is_enforced=$setting_value
    setting_value=$(read_setting enforce_extra "$settings_file")
    [ -z "$setting_value" ] || extra_pattern=$setting_value
    setting_value=$(read_setting enforce_except "$settings_file")
    [ -z "$setting_value" ] || except_pattern=$setting_value
done
case $is_enforced in
    false | 0 | no | off) exit 0 ;;
esac
# No runner here: refusing would only block the work.
if ! command -v silence >/dev/null 2>&1 && [ ! -x "$project_top/scripts/silence" ]; then
    exit 0
fi

# The commands that print pages when they work. Matched against each command of the line,
# with leading VAR=value assignments and wrappers (env, time, nice, timeout, bimq/bimproc
# run --) removed, and words separated by single spaces.
noisy_pattern='^((python[0-9.]* -m )?(pytest|tox|nox|mypy|pyright|pylint|flake8|pydoclint|coverage run)|ruff (check|format)|ty check|black|isort)( |$)'
noisy_pattern="$noisy_pattern"'|^uv (sync|lock|pip (install|sync)|build|run (python[0-9.]* -m )?(pytest|tox|nox|mypy|pyright|pylint|flake8|pydoclint|ruff|ty|black|coverage|(python[0-9.]* )?(\./)?manage\.py (test|migrate|collectstatic)))( |$)'
noisy_pattern="$noisy_pattern"'|^pip[0-9.]* install( |$)|^(python[0-9.]* )?(\./)?manage\.py (test|migrate|collectstatic)( |$)'
noisy_pattern="$noisy_pattern"'|^(npm|pnpm|yarn|bun) (install|i|ci|add|test|t)( |$)'
noisy_pattern="$noisy_pattern"'|^(npm|pnpm|yarn|bun) run (build|test|lint|check|typecheck|type-check|e2e)([: ]|$)'
noisy_pattern="$noisy_pattern"'|^(npx |bunx |pnpm exec |yarn )?(tsc|vitest|jest|eslint|oxlint|vue-tsc|knip|stryker|playwright test|prettier --check|oxfmt --check)( |$)'
noisy_pattern="$noisy_pattern"'|^cargo (build|b|test|t|check|c|clippy|nextest|doc|bench|install|deny|update|fetch)( |$)'
noisy_pattern="$noisy_pattern"'|^go (build|test|vet|install|generate|mod download)( |$)'
noisy_pattern="$noisy_pattern"'|^(flutter|dart) (test|build|analyze|pub get|pub upgrade)( |$)'
noisy_pattern="$noisy_pattern"'|^(\./gradlew|gradle|\./mvnw|mvn|make|ninja|cmake --build|meson compile|bazel (build|test)|dotnet (build|test|restore))( |$)'
noisy_pattern="$noisy_pattern"'|^(docker|podman) (build|compose build|pull)( |$)'
[ -z "$extra_pattern" ] || noisy_pattern="$noisy_pattern|$extra_pattern"

# One line per command of the command line: split on ; & && | || and newlines outside
# quotes; inside quotes (sh -c '...') stays with its command; here-document bodies are
# text, not commands. Then prefixes go, the runner itself marks its command as fine ("-"),
# and the others print as they will be matched.
normalized_commands=$(printf '%s\n' "$command_text" | awk '
    heredoc_end != "" {
        candidate = $0
        if (heredoc_strips_tabs) sub(/^\t+/, "", candidate)
        if (candidate == heredoc_end) heredoc_end = ""
        next
    }
    {
        line = $0
        if (match(line, /<<-?[ \t]*["\047]?[A-Za-z_][A-Za-z0-9_]*["\047]?/) && substr(line, RSTART, 3) != "<<<") {
            heredoc_end = substr(line, RSTART, RLENGTH)
            heredoc_strips_tabs = (substr(heredoc_end, 3, 1) == "-")
            sub(/^<<-?[ \t]*["\047]?/, "", heredoc_end)
            sub(/["\047]$/, "", heredoc_end)
        }
        for (position = 1; position <= length(line); position++) {
            character = substr(line, position, 1)
            if (quote != "") {
                if (character == "\\" && quote == "\"") { segment = segment character substr(line, position + 1, 1); position++; continue }
                if (character == quote) quote = ""
                segment = segment character
                continue
            }
            if (character == "\\") { segment = segment character substr(line, position + 1, 1); position++; continue }
            if (character == "\047" || character == "\"") { quote = character; segment = segment character; continue }
            # `2>&1`, `>&2` and `&>` redirect: their & separates nothing.
            if (character == "&" && (substr(line, position - 1, 1) == ">" || substr(line, position + 1, 1) == ">")) { segment = segment character; continue }
            if (character == ";" || character == "&" || character == "|") { print segment; segment = ""; continue }
            segment = segment character
        }
        if (quote == "") { print segment; segment = "" } else segment = segment " "
    }
    END { if (segment != "") print segment }' |
    awk '
        {
            gsub(/[ \t\r]+/, " ")
            sub(/^[ (]+/, "")
            sub(/ +$/, "")
            original_command = $0
            # Prefixes: assignments, then wrappers, as long as one goes.
            do {
                before = $0
                sub(/^[A-Za-z_][A-Za-z0-9_]*=("[^"]*"|\047[^\047]*\047|[^ ]*) */, "")
                sub(/^(env|time|command|exec|nohup) +/, "")
                sub(/^nice +(-n +-?[0-9]+ +)?/, "")
                sub(/^timeout +(-[a-z]+ +([^ -][^ ]* +)?)*[0-9.]+[smhd]? +/, "")
                sub(/^(bimq|bimproc) +run +([^ ]+ +)*-- +/, "")
            } while ($0 != before)
            if ($0 == "") next
            # `uv run [options] <tool>` and `uvx [options] <tool>`: drop the options (and the
            # values of those that take one), so the tool after them is what gets matched.
            word_count = split($0, words, " ")
            if ((words[1] == "uv" && words[2] == "run") || words[1] == "uvx") {
                word_index = (words[1] == "uvx") ? 2 : 3
                while (word_index <= word_count && words[word_index] ~ /^-/) {
                    if (words[word_index] !~ /=/ && words[word_index] ~ /^(--with|--with-editable|--with-requirements|--python|-p|--project|--package|--directory|--env-file|--group|--extra|--index|--default-index|--isolated-from|-w)$/) word_index++
                    word_index++
                }
                rebuilt = "uv run"
                for (; word_index <= word_count; word_index++) rebuilt = rebuilt " " words[word_index]
                $0 = rebuilt
            }
            split($0, words, " ")
            if (words[1] ~ /(^|\/)(silence|silence\.cmd|quiet\.sh)$/) { print "-"; next }
            print $0 "\t" original_command
        }')

refused_command=""
refused_original_command=""
tab_character=$(printf '\t')
while IFS= read -r command_line_entry; do
    [ "$command_line_entry" != "-" ] || continue
    normalized_command=${command_line_entry%%"$tab_character"*}
    original_command=${command_line_entry#*"$tab_character"}
    printf '%s\n' "$normalized_command" | grep -Eq -e "$noisy_pattern" || continue
    case " $normalized_command " in
        *" --version "* | *" --help "* | *" -V "* | *" -h "*) continue ;;
    esac
    if [ -n "$except_pattern" ] && printf '%s\n' "$normalized_command" | grep -Eq -e "$except_pattern"; then
        continue
    fi
    refused_command=$normalized_command
    refused_original_command=$original_command
    break
done <<EOF
$normalized_commands
EOF
[ -n "$refused_command" ] || exit 0

# A label from the tool's name: `uv run pytest`, `npm run lint` and `python -m mypy` name
# the tool after the launcher.
suggested_label=$(printf '%s\n' "$refused_command" | awk '{
    label = $1
    if (($1 == "uv" || $1 == "npm" || $1 == "pnpm" || $1 == "yarn" || $1 == "bun") && $2 == "run") label = $3
    else if ($1 ~ /^python/ && $2 == "-m") label = $3
    else if ($1 ~ /^(npx|bunx)$/) label = $2
    else if ($1 ~ /^(cargo|go|flutter|dart|npm|pnpm|yarn|bun|uv|docker|podman|dotnet)$/) label = $1 "-" $2
    sub(/.*\//, "", label)
    gsub(/[^A-Za-z0-9._-]/, "-", label)
    print label
}')
cat >&2 <<EOF
silence-is-golden: \`$refused_original_command\` prints pages when it works. Run it through the quiet runner, so only its result line reaches your context:
  silence $suggested_label $refused_original_command
On failure you get the log's last lines and its path (var/tmp/$suggested_label.log): grep it, never read it whole. Wrap each noisy command of a chain on its own.
EOF
exit 2
