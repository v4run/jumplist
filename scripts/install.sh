#!/usr/bin/env bash
# Build a release, install it to /Applications and (re)launch it.
set -euo pipefail
cd "$(dirname "$0")/.."
scripts/bundle.sh release
pkill -x Jumplist || true
ditto build/Jumplist.app /Applications/Jumplist.app
open /Applications/Jumplist.app
