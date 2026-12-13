#!/bin/zsh
set -euo pipefail
ROOT="${0:A:h}"
mkdir -p "$ROOT/.build/app-build"
xcrun swiftc -swift-version 5 -module-cache-path "$ROOT/.build/native-mock-cache" "$ROOT/Sources/Automation.swift" "$ROOT/Tests/AutomationTests.swift" -o "$ROOT/.build/app-build/automation-tests"
"$ROOT/.build/app-build/automation-tests"
xcrun swiftc -swift-version 5 -module-cache-path "$ROOT/.build/native-mock-cache" "$ROOT/Sources/Models.swift" "$ROOT/Tests/Tests.swift" -o "$ROOT/.build/app-build/core-tests"
"$ROOT/.build/app-build/core-tests"
xcrun swiftc -swift-version 5 -module-cache-path "$ROOT/.build/native-mock-cache" "$ROOT/Sources/Models.swift" "$ROOT/Sources/AudioConversion.swift" "$ROOT/Tests/AudioConversionTests.swift" -o "$ROOT/.build/app-build/audio-tests"
"$ROOT/.build/app-build/audio-tests"
xcrun swiftc -swift-version 5 -module-cache-path "$ROOT/.build/native-mock-cache" "$ROOT/Sources/Models.swift" "$ROOT/Sources/Automation.swift" "$ROOT/Sources/SharedFrame.swift" "$ROOT/Sources/Capture.swift" "$ROOT/Tests/CaptureConfigurationTests.swift" -o "$ROOT/.build/app-build/config-tests"
"$ROOT/.build/app-build/config-tests"

xcrun swiftc -swift-version 5 -module-cache-path "$ROOT/.build/native-mock-cache" "$ROOT/Sources/Models.swift" "$ROOT/Sources/Automation.swift" "$ROOT/Sources/MeetingWatcher.swift" "$ROOT/Tests/WatcherTests.swift" -o "$ROOT/.build/app-build/watcher-tests"
"$ROOT/.build/app-build/watcher-tests"

xcrun swiftc -swift-version 5 -module-cache-path "$ROOT/.build/native-mock-cache" "$ROOT/Sources/Models.swift" "$ROOT/Sources/Automation.swift" "$ROOT/Sources/MeetProtocol.swift" "$ROOT/Tests/MeetTests.swift" -o "$ROOT/.build/app-build/meet-tests"
"$ROOT/.build/app-build/meet-tests"
node "$ROOT/Tests/meet-extension.test.cjs"

xcrun swiftc -swift-version 5 -module-cache-path "$ROOT/.build/native-mock-cache" "$ROOT/Sources/Automation.swift" "$ROOT/Sources/Models.swift" "$ROOT/Tests/TeamsWindowTests.swift" -o "$ROOT/.build/app-build/teams-window-tests"
"$ROOT/.build/app-build/teams-window-tests"
