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

# App icon: an Icon Composer .icon bundle (light + dark) compiled by actool, plus a classic
# .icns (light) for macOS 14-15. Source PNGs come from scripts/make-icon.swift.
# (actool ignores "luminosity: dark" images in a plain appiconset and per-appearance image
# swaps in a .icon, so the dark art is a second layer that the light layer fades out over.)
RES="$PWD/$APP/Contents/Resources"
mkdir -p "$RES"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
ICON="$TMP/AppIcon.icon"
mkdir -p "$ICON/Assets"
cp Resources/AppIcon/light-1024.png Resources/AppIcon/dark-1024.png "$ICON/Assets/"
cat > "$ICON/icon.json" <<'JSON'
{
  "fill": "automatic",
  "groups": [{
    "layers": [
      {"image-name": "light-1024.png", "name": "light",
       "opacity-specializations": [{"appearance": "dark", "value": 0}]},
      {"image-name": "dark-1024.png", "name": "dark"}
    ]
  }],
  "supported-platforms": {"squares": ["macOS"]}
}
JSON
xcrun actool --compile "$RES" --platform macosx --minimum-deployment-target 14.0 \
  --app-icon AppIcon --output-partial-info-plist "$TMP/partial.plist" "$ICON" >"$TMP/actool.log" || { cat "$TMP/actool.log" >&2; exit 1; }

ICONSET="$TMP/AppIcon.iconset"
mkdir -p "$ICONSET"
for spec in "16 1" "16 2" "32 1" "32 2" "128 1" "128 2" "256 1" "256 2" "512 1" "512 2"; do
  set -- $spec
  name="icon_$1x$1.png"
  [ "$2" = 2 ] && name="icon_$1x$1@2x.png"
  sips -z $(( $1 * $2 )) $(( $1 * $2 )) Resources/AppIcon/light-1024.png --out "$ICONSET/$name" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$RES/AppIcon.icns"

codesign --force -s "$ID" "$APP"
echo "Built $APP (signed with '$ID')"
