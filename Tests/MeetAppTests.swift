import AppKit

@main struct MeetAppTests {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        let app = BridgeApp()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("meet-app-test-\(UUID())")
        app.store = SessionStore(root: root)
        let session = try app.store.create(title: "仮想Meet", target: "テストのみ")
        app.sessions = [session]; app.activeID = session.id; app.selectedID = session.id
        app.activeMeetID = "12345678-1234-1234-1234-123456789abc"
        app.preferences.setupComplete = true; app.preferences.meetEnabled = true; app.followShares = true
        app.startedAt = ProcessInfo.processInfo.systemUptime
        for n in 1...20 {
            let e = MeetEvent(version:1,session:app.activeMeetID!,meetingCode:"abc-defg-hij",sequence:n,joined:true,sharing:"unknown",sentAt:Date().timeIntervalSince1970,image:nil)
            _ = app.receiveMeet(e)
            app.setVisualStatus(.unknown("Meetの共有映像を確認できません · 音声は記録中"), sessionID:session.id)
        }
        guard app.sessions[0].visualEvents?.count == 1 else { throw bridgeError("音声のみ会議の状態が毎秒交互に保存される: \(app.sessions[0].visualEvents?.count ?? 0)") }
        let old = app.activeMeetID!, fresh = "22345678-1234-1234-1234-123456789abc"
        app.activeMeetCode = "abc-defg-hij"
        var state = MeetPresence()
        for (id, t) in [(old, 0.0), (fresh, 5.0)] {
            for n in 1...2 { _ = state.receive(MeetEvent(version:1,session:id,meetingCode:"abc-defg-hij",sequence:n,joined:true,sharing:"unknown",sentAt:1000,image:nil), now:t + Double(n)) }
        }
        _ = state.expire(now:15); app.meetPresence = state
        app.handleMeetEvent(.end(old), observation:nil)
        await Task.yield()
        guard app.activeID == session.id, app.activeMeetID == fresh, !app.stopping else { throw bridgeError("Appが再読み込み後の同じMeetを継続できない") }
        app.receiveVideoState(true, sessionID: "別の会議", fullWindow: true)
        guard !app.videoRecording else { throw bridgeError("古い会議の映像通知を採用した") }
        app.receiveVideoState(true, sessionID: session.id, fullWindow: true)
        guard app.videoRecording else { throw bridgeError("映像書き込み成功を小窓に反映していない") }
        app.receiveVideoState(false, sessionID: session.id, fullWindow: true)
        guard !app.videoRecording, app.activeID == session.id else { throw bridgeError("映像欠落で会議を終了した、または映像ありのまま表示した") }
        app.stopping = true
        app.receiveVideoState(true, sessionID: session.id, fullWindow: true)
        guard !app.videoRecording else { throw bridgeError("停止中に遅れて届いた映像通知を採用した") }
        print("PASS: 映像成功・欠落を表示へ反映、別会議/停止中の古い通知を除外")
        print("PASS: Appの20回の無画像通知と映像側応答で状態履歴は1件。実録画なし。")
    }
}
