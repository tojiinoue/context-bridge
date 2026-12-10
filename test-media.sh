#!/bin/zsh
set -euo pipefail
ROOT="${0:A:h}"
BUILD="$ROOT/.build/app-build"
FIXTURE="${1:-$ROOT/.build/export-fixture}"
mkdir -p "$BUILD"
for item in video.mp4 mic.wav system.wav; do
  [[ -f "$FIXTURE/$item" ]] || { print "合成素材が必要です: $FIXTURE/$item"; exit 1; }
done
for name in ExportTests AudioOnlyExportTests GappedExportTests; do
  xcrun swiftc -swift-version 5 -module-cache-path "$ROOT/.build/native-mock-cache" "$ROOT/Sources/Models.swift" "$ROOT/Sources/Exporter.swift" "$ROOT/Tests/$name.swift" -o "$BUILD/$name"
  "$BUILD/$name" "$FIXTURE"
done
for name in SharedFrameTests CaptureWriterTests; do
  xcrun swiftc -swift-version 5 -module-cache-path "$ROOT/.build/native-mock-cache" "$ROOT/Sources/Models.swift" "$ROOT/Sources/Automation.swift" "$ROOT/Sources/SharedFrame.swift" "$ROOT/Sources/Capture.swift" "$ROOT/Tests/$name.swift" -o "$BUILD/$name"
  "$BUILD/$name" "$BUILD/media-writer"
done
print 'PASS: 合成メディア5スイート（実画面・マイクは収録しません）'
