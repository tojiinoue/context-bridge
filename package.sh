#!/bin/zsh
set -euo pipefail
ROOT="${0:A:h}"
STAGE="$ROOT/.build/portable-release/Context Bridge AppleSilicon"
mkdir -p "$STAGE" "$ROOT/dist"
ditto "$ROOT/Context Bridge.app" "$STAGE/Context Bridge.app"
cp "$ROOT/INSTALL-JA.txt" "$ROOT/README.md" "$ROOT/THIRD_PARTY.md" "$STAGE/"
ditto "$ROOT/MeetExtension" "$STAGE/MeetExtension"
cp "$ROOT/MEET-SETUP.md" "$STAGE/"
ditto "$ROOT/docs" "$STAGE/docs"
codesign --verify --deep --strict "$STAGE/Context Bridge.app"
ditto -c -k --sequesterRsrc --keepParent "$STAGE" "$ROOT/dist/Context-Bridge-0.5.0-AppleSilicon.zip"
print "Packaged: $ROOT/dist/Context-Bridge-0.5.0-AppleSilicon.zip"
