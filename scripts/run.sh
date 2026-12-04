#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
pkill -x Jumplist || true
scripts/bundle.sh debug
open build/Jumplist.app
