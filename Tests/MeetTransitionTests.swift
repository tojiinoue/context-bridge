import AppKit

@main struct MeetTransitionTests {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("meet-transition-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let a = "12345678-1234-1234-1234-123456789abc"
        let b = "22345678-1234-1234-1234-123456789abc"
        let reloaded = "32345678-1234-1234-1234-123456789abc"

        func makeApp(_ folder: String) throws -> BridgeApp {
            let app = BridgeApp()
            app.store = SessionStore(root: root.appendingPathComponent(folder))
            // Beginning a recording must stop at this real preflight error, before
            // accessing screen/mic or starting a local server.
            app.transcriber = Transcriber(executable: root.appendingPathComponent("missing-engine"), model: root.appendingPathComponent("missing-model"))
            app.preferences.setupComplete = true; app.preferences.meetEnabled = true
            let saved = try app.store.create(title: "合成Meet A", target: "実収録なし")
            app.sessions = [saved]; app.selectedID = saved.id; app.activeID = saved.id
            app.activeMeetID = a; app.activeMeetCode = "aaa-bbbb-ccc"
            app.startedAt = ProcessInfo.processInfo.systemUptime
            return app
        }
        func send(_ app: BridgeApp, _ id: String, _ n: Int, _ joined: Bool, code: String? = nil) {
            _ = app.receiveMeet(MeetEvent(version: 1, session: id, meetingCode: code ?? (id == a ? "aaa-bbbb-ccc" : "ddd-eeee-fff"), sequence: n, joined: joined, sharing: "unknown", sentAt: Date().timeIntervalSince1970, image: nil))
        }
        func settle() async { for _ in 0..<100 { await Task.yield() } }

        let next = try makeApp("next")
        send(next, a, 1, true); send(next, a, 2, true)
        send(next, a, 3, false) // A has been left, but its exit debounce has not elapsed.
        send(next, b, 1, true); send(next, b, 2, true)
        await settle()
        guard next.activeMeetID == a, next.transient.isEmpty else { throw bridgeError("前の会議の停止前に別の会議へ切り替えた") }
        send(next, a, 4, false); send(next, a, 5, false)
        await settle()
        guard next.activeID == nil else { throw bridgeError("前のMeetを停止しなかった") }
        next.transient = ""
        send(next, b, 3, true)
        await settle()
        guard next.transient.contains("自動記録を開始できません") else { throw bridgeError("前のMeetの停止後、次の会議の開始処理へ進まない") }
        next.transient = ""
        for n in 4...10 { send(next, b, n, true) }
        await settle()
        guard next.transient.isEmpty else { throw bridgeError("開始失敗した会議を通知ごとに再試行した") }

        let stopped = try makeApp("manual-stop")
        send(stopped, a, 1, true); send(stopped, a, 2, true)
        stopped.suppressCurrentMeeting()
        await stopped.stopRecording()
        stopped.transient = ""
        for n in 3...10 { send(stopped, a, n, true) }
        send(stopped, reloaded, 1, true, code: "aaa-bbbb-ccc")
        send(stopped, reloaded, 2, true, code: "aaa-bbbb-ccc")
        await settle()
        guard stopped.transient.isEmpty, stopped.activeID == nil else { throw bridgeError("手動停止したMeetを継続通知・再読み込みで再開した") }

        let departed = try makeApp("queued-exit")
        send(departed, a, 1, true); send(departed, a, 2, true)
        await departed.stopRecording()
        departed.transient = ""
        send(departed, a, 3, true) // Schedules a start; leave before that task runs.
        send(departed, a, 4, false); send(departed, a, 5, false); send(departed, a, 6, false)
        await settle()
        guard departed.transient.isEmpty, departed.activeID == nil else { throw bridgeError("開始待ちの間に退出した会議の開始処理へ進んだ") }
        print("PASS: 連続するMeetの開始取りこぼしを回復、記録中の切替を拒否、失敗・手動停止・再読み込みの抑止を保持")
        print("PASS: 開始タスク実行前に退出した会議を除外")
    }
}
