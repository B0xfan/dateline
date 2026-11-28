#!/bin/zsh
# Starts a release in the cloud (workflow release.yml, which runs scripts/release.sh there) from main and prints the run URL. No compiling on this Mac.
#   scripts/cloud-release.sh "What is new" --beta      test version, John's Mac only (new features go here first)
#   scripts/cloud-release.sh "What is new" --publish   everyone
#   scripts/cloud-release.sh "What is new"             dry run: builds and checks, publishes nothing
#   scripts/cloud-release.sh --promote v0.1.N          gives that test version to everyone
# shortcut: one line of notes (a workflow input is one line); allow several if a release needs them.
set -euo pipefail
cd "$(dirname "$0")/.."
if [ "${1:-}" = "--promote" ]; then MODE=promote; NOTES="${2:?Which test version, e.g. v0.1.61}"
else NOTES="${1:?Say what is new}"; MODE="${2:-dry-run}"; MODE="${MODE#--}"; fi
[[ "$MODE" =~ ^(beta|publish|promote|dry-run)$ ]] || { echo "Mode is --beta, --publish or --promote"; exit 1; }
[ "$(git rev-parse main)" = "$(git rev-parse origin/main)" ] || { echo "main is not pushed: the cloud releases what is on GitHub"; exit 1; }
gh workflow run release.yml --ref main -f mode="$MODE" -f notes="$NOTES"
sleep 4   # the new run needs a moment to appear in the list
gh run list --workflow release.yml --limit 1 --json url -q '.[0].url'
