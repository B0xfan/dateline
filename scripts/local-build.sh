#!/bin/zsh
# Niced, one-job build of the app (full speed in the cloud). Does not install or launch anything.
set -euo pipefail
cd "$(dirname "$0")/.."
# In the cloud (CI) nothing else runs, so full speed there.
N=(taskpolicy -b nice -n 19); J=1; [ -z "${CI:-}" ] || { N=(); J=3; }
$N swift build -c release -j $J
$N .build/release/Dateline --selftest
$N scripts/make-app.sh
