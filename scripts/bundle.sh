#!/usr/bin/env bash
# Usage: scripts/bundle.sh [debug|release]
# Signing identity from $JUMPLIST_SIGN_ID (default "Jumplist Dev"; "-" = ad-hoc).
set -euo pipefail
cd "$(dirname "$0")/.."
CFG="${1:-debug}"
ID="${JUMPLIST_SIGN_ID:-Jumplist Dev}"

# Same check as make-dev-cert.sh: only valid (trusted) code-signing identities count.
if [ "$ID" != "-" ] && ! security find-identity -v -p codesigning | grep -F "\"$ID\"" >/dev/null; then
  echo "error: no valid code-signing identity '$ID' in the keychain." >&2
  echo "Run scripts/make-dev-cert.sh first (or set JUMPLIST_SIGN_ID)." >&2
  exit 1
fi

swift build -c "$CFG"
BIN="$(swift build -c "$CFG" --show-bin-path)/Jumplist"

APP="build/Jumplist.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN" "$APP/Contents/MacOS/Jumplist"
cp Resources/Info.plist "$APP/Contents/Info.plist"
codesign --force -s "$ID" "$APP"
echo "Built $APP (signed with '$ID')"
