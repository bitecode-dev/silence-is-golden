#!/bin/sh
# Run inside the Windows VM by agents-on-vm.sh, with Git Bash: feed the installed Claude Code
# plugin's hook one recorded tool call (C:\sac\<$1>-tool-call.json) and print its stderr
# and "exit <status>".
for hook_script in ~/.claude/plugins/cache/silence-is-golden/silence-is-golden/*/hooks/require-silence.sh; do break; done
sh "$hook_script" <"/c/sac/$1-tool-call.json" 2>&1
echo "exit $?"
