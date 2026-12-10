#!/bin/zsh
# Blocks compiling, rendering or self-testing Dateline on John's Mac (John, 2026-12-09: "No build it in github please").
# Cases to re-check after a change: .claude/hooks/no-local-build-cases.txt (wanted exit code|command).
# Quoted text and heredoc bodies are dropped first, so commit messages and notes that name a build step pass;
# then each command in the line (split at && || ; | ( and new lines) is checked by what it starts with.
cmd=$(jq -r '.tool_input.command // ""')
lead='^[[:space:]]*((rtk|time|nice|nohup|timeout|command|caffeinate|xcrun|sudo|taskpolicy|env|bash|zsh|sh|exec|if|while|until|then|do|else|echo|\$)[[:space:]]+|-[^[:space:]]+[[:space:]]+|[0-9]+[[:space:]]+|[A-Z_]+=[^[:space:]]*[[:space:]]+)*'
run='(([^[:space:]]*/)?swift[[:space:]]+(build|run|test)|([^[:space:]]*/)?swiftc|([^[:space:]]*/)?xcodebuild([[:space:]].*)?[[:space:]](build|archive|test|-scheme)([[:space:]]|$)|([^[:space:]]*/)?Dateline[[:space:]].*--(selftest|render|accounts-check|a4-check)|open[[:space:]].*Dateline.*--args.*--(selftest|render|accounts-check|a4-check)|([^[:space:]]*/)?(local-build|render-widgets|make-app|release)\.sh)'
if print -r -- "$cmd" | perl -0pe '
  s/(<<-?\s*["\x27]?(\w+)["\x27]?[^\n]*)\n.*?\n[ \t]*\2(?=\n|$)/$1/sg;  # heredoc bodies
  s/"(?:[^"\\]|\\.)*"/""/g; s/\x27[^\x27]*\x27/\x27\x27/g;              # quoted text
  s/&&|\|\||;|\||\$?\(/\n/g' | grep -qE "$lead$run"; then
  echo "Blocked: Dateline is never built on John's Mac. Push and run scripts/cloud-build.sh [branch], or let the build after a push to main check it." >&2
  exit 2
fi
exit 0
