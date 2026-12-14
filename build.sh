#!/bin/zsh
set -euo pipefail
ROOT="${0:A:h}"
APP="$ROOT/Context Bridge.app"
RUNTIME="$ROOT/.build/native-runtime"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$ROOT/.build/app-build"
zsh "$ROOT/build-icon.sh"
xcrun swiftc -swift-version 5 -O -module-cache-path "$ROOT/.build/native-mock-cache" -target arm64-apple-macosx14.0 -framework AppKit -framework ScreenCaptureKit -framework AVFoundation -framework IOKit "$ROOT"/Sources/*.swift -o "$APP/Contents/MacOS/ContextBridge"
cp "$RUNTIME/whisper-build-1.9.6/bin/whisper-cli" "$APP/Contents/Resources/whisper-cli"
if [[ ! -f "$APP/Contents/Resources/ggml-small.bin" ]]; then cp "$RUNTIME/ggml-small.bin" "$APP/Contents/Resources/ggml-small.bin"; fi
cp "$RUNTIME/whisper.cpp-96ec4d9823e9d0211944172da35f9f29134af990/LICENSE" "$APP/Contents/Resources/whisper-LICENSE.txt"
cp "$ROOT/Whisper-model-LICENSE.txt" "$APP/Contents/Resources/Whisper-model-LICENSE.txt"
python3 - "$APP/Contents/Info.plist" <<'PY'
import plistlib,sys
from pathlib import Path
Path(sys.argv[1]).write_bytes(plistlib.dumps({
 'CFBundleExecutable':'ContextBridge','CFBundleIdentifier':'local.contextbridge.preview',
 'CFBundleName':'Context Bridge','CFBundleDisplayName':'Context Bridge','CFBundlePackageType':'APPL',
 'CFBundleVersion':'10','CFBundleShortVersionString':'0.6.1','LSMinimumSystemVersion':'14.0',
 'CFBundleIconFile':'AppIcon',
 'NSHighResolutionCapable':True,
 'NSMicrophoneUsageDescription':'会議中の自分の発言を録音し、このMacで文字起こしします。',
 'NSScreenCaptureUsageDescription':'選択した画面とPC音声を記録し、必要な区間を切り出します。'
}))
PY
codesign --force --sign - "$APP/Contents/Resources/whisper-cli"
codesign --force --sign - "$APP"
zsh "$ROOT/test.sh"
print "Built: $APP"
