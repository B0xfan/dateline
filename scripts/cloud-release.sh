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
else
  NOTES="${1:?Say what is new}"; MODE="${2:---dry-run}"
  [[ "$MODE" =~ ^--(beta|publish|dry-run)$ ]] || { echo "After the notes: --beta, --publish or nothing (dry run). Promote is: --promote v0.1.N"; exit 1; }
  MODE="${MODE#--}"
fi
git fetch -q origin main
[ "$(git rev-parse main)" = "$(git rev-parse origin/main)" ] || { echo "main differs from GitHub's main: push or pull first"; exit 1; }
[ -z "$(gh run list --workflow release.yml --json status -q '.[] | select(.status != "completed") | .status')" ] || { echo "A release is already running or waiting"; exit 1; }
SINCE=$(date -u +%Y-%m-%dT%H:%M:%SZ)
gh workflow run release.yml --ref main -f mode="$MODE" -f notes="$NOTES"
for i in {1..20}; do   # the new run takes a few seconds to appear
  URL=$(gh run list --workflow release.yml --event workflow_dispatch --limit 5 --json createdAt,url -q "[.[] | select(.createdAt >= \"$SINCE\")][0].url")
  [ -n "$URL" ] && { echo "$URL"; exit 0; }
  sleep 3
done
echo "Started, but the run did not appear yet: gh run list --workflow release.yml"
