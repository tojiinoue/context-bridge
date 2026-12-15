#!/bin/zsh
set -euo pipefail
ROOT="${0:A:h}"
BUILD="$ROOT/.build/app-build"
mkdir -p "$BUILD"
xcrun swiftc -swift-version 5 -module-cache-path "$ROOT/.build/native-mock-cache" "$ROOT/Sources/Models.swift" "$ROOT/Sources/MeetProtocol.swift" "$ROOT/Sources/MeetServer.swift" "$ROOT/Tests/MeetServerTests.swift" -o "$BUILD/meet-server-tests"
"$BUILD/meet-server-tests"
SOURCES=()
for file in "$ROOT"/Sources/*.swift; do
  [[ "${file:t}" == "main.swift" ]] || SOURCES+=("$file")
done
xcrun swiftc -swift-version 5 -module-cache-path "$ROOT/.build/native-mock-cache" "${SOURCES[@]}" "$ROOT/Tests/MeetAppTests.swift" -o "$BUILD/meet-app-tests"
"$BUILD/meet-app-tests"

xcrun swiftc -swift-version 5 -module-cache-path "$ROOT/.build/native-mock-cache" "${SOURCES[@]}" "$ROOT/Tests/RecordingStopTests.swift" -o "$BUILD/recording-stop-tests"
"$BUILD/recording-stop-tests"

xcrun swiftc -swift-version 5 -module-cache-path "$ROOT/.build/native-mock-cache" "${SOURCES[@]}" "$ROOT/Tests/MeetTransitionTests.swift" -o "$BUILD/meet-transition-tests"
"$BUILD/meet-transition-tests"
