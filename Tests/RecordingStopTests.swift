import AppKit

@main struct RecordingStopTests {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        let app = BridgeApp()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("recording-stop-test-\(UUID())")
        app.store = SessionStore(root: root)
        var session = try app.store.create(title: "合成の停止検証", target: "実録画なし")
        session.expectedSources = ["video", "system"]
        app.sessions = [session]; app.activeID = session.id; app.selectedID = session.id
        app.startedAt = ProcessInfo.processInfo.systemUptime
        let failure = "録画対象のウィンドウが閉じられました"
        await app.stopRecording(failure: failure)
        guard app.transient.contains(failure) else { throw bridgeError("録画停止の原因を保存通知で上書きした") }
        guard app.transient.contains("記録データはありません"), !app.transient.contains("保存しました") else { throw bridgeError("映像も音声もないのに保存済みと表示した") }
        guard app.activeID == nil, !app.stopping else { throw bridgeError("失敗後も記録中のまま") }
        let loaded = try app.store.loadSessions()
        guard loaded.first?.state == "stopped" else { throw bridgeError("停止状態を保存していない") }

        var audioOnly = try app.store.create(title: "音声のみ", target: "合成メタデータ")
        audioOnly.expectedSources = ["video", "system"]
        audioOnly.chunks = [MediaChunk(file: "media/system.caf", kind: "system", start: 0, duration: 2)]
        app.sessions = [audioOnly]; app.activeID = audioOnly.id; app.selectedID = audioOnly.id
        app.startedAt = ProcessInfo.processInfo.systemUptime
        await app.stopRecording()
        guard app.transient.contains("映像は保存されませんでした"), app.transient.contains("音声の記録を保存しました") else { throw bridgeError("音声のみの保存を正しく表示していない") }
        print("PASS: 録画停止理由を保持、空の記録と音声のみ保存を区別、停止状態を永続化")
    }
}
