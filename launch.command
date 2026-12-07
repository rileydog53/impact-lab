#!/bin/bash
# Opens Impact Lab: the shared test build on the Desktop, as it is. It never builds anything, so it can
# never open or make an older app from whatever branch this folder happens to be on. The test build is
# refreshed only from main. Any arguments are passed to the app.
set -euo pipefail
bundle="$HOME/Desktop/Impact Lab (test build).app"
if [ ! -d "$bundle" ]; then
  echo "There is no test build on the Desktop yet. Ask Claude to build one."
  exit 1
fi
open -n "$bundle" --args "$@"
