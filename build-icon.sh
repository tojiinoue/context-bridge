#!/bin/zsh
set -euo pipefail
ROOT="${0:A:h}"
ICONSET="$ROOT/.build/AppIcon.iconset"
mkdir -p "$ICONSET" "$ROOT/Context Bridge.app/Contents/Resources"
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" "$ROOT/Assets/AppIcon.png" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
  double=$((size * 2))
  sips -z "$double" "$double" "$ROOT/Assets/AppIcon.png" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$ROOT/Context Bridge.app/Contents/Resources/AppIcon.icns"
