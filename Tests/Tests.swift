import Foundation

@main struct CoreTests {
    static func main() throws {
        var checks = 0
        func check(_ value: @autoclosure () -> Bool, _ message: String) {
            guard value() else { fputs("FAIL: \(message)\n", stderr); exit(1) }
            checks += 1; print("PASS: \(message)")
        }
        check(TimeRange(start: 0, end: 0).isValid == false, "空区間を拒否")
        check(TimeRange(start: -.infinity, end: 3).isValid == false, "非有限値を拒否")
        let range = TimeRange(start: 10, end: 20)
        check(range.overlaps(start: 8, end: 12), "開始をまたぐ発言を含める")
        check(!range.overlaps(start: 20, end: 22), "末尾の次の発言を除く")
        var choice = RangeSelection()
        choice.preset(180, duration: 100, live: true)
        check(choice.range.start == 0 && choice.range.end == 100, "短い会議の直近3分")
        choice.update(duration: 200)
        check(choice.range.start == 20 && choice.range.end == 200, "直近区間は現在に追従")
        choice.freeze(); choice.earlier(); choice.update(duration: 300)
        check(choice.range.start == 0 && choice.range.end == 200, "確認した範囲を固定し開始をゼロで止める")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SessionStore(root: root)
        var session = try store.create(title: "テスト", target: "画面1")
        session.duration = 30; session.state = "recording"
        session.utterances = [Utterance(start: 8, end: 12, source: "system", text: "境界の発言")]
        try store.save(session)
        let loaded = try store.loadSessions()
        check(loaded.count == 1 && loaded[0].id == session.id && loaded[0].state == "interrupted", "保存済みセッションの復旧")
        check(session.selectedUtterances(range).count == 1, "書き出す発言とプレビューの一致")
        let bad = root.appendingPathComponent("broken", isDirectory: true)
        try FileManager.default.createDirectory(at: bad, withIntermediateDirectories: true)
        try Data("{".utf8).write(to: bad.appendingPathComponent("session.json"))
        let recovered = try store.loadSessions()
        check(recovered.count == 1, "壊れた履歴が他の履歴を隠さない")
        check(MeetingSignal.matches(process: "MSTeams", name: "Video Wake Lock", type: "PreventUserIdleDisplaySleep") == nil, "Teams待機画面を会議と誤認しない")
        check(MeetingSignal.matches(process: "MSTeams", name: "Call in progress", type: "") == "Microsoft Teams", "Teams通話を検出")
        check(MeetingSignal.matches(process: "Google Chrome", name: "WebRTC has active PeerConnections", type: "") == "Google Chrome", "ブラウザ通話を検出")
        check(MeetingSignal.matches(process: "Google Chrome", name: "Playing video", type: "NoIdleSleepAssertion") == nil, "動画再生を通話と誤認しない")
        let json = Data(#"{"transcription":[{"offsets":{"from":500,"to":2000},"text":" テスト "}]}"#.utf8)
        let words = try WhisperResult.parse(json, chunkStart: 10, chunkDuration: 3, source: "mic")
        check(words.count == 1 && words[0].start == 10.5 && words[0].end == 12 && words[0].text == "テスト", "認識結果を元音声の時刻へ戻す")
        check(MeetingSignal.matches(process: "Webex", name: "Webex app update", type: "") == nil, "アプリ更新を通話と判定しない")
        check(MeetingSignal.matches(process: "zoom.us", name: "Playing video", type: "PreventUserIdleDisplaySleep") == nil, "Zoomの汎用スリープ抑止を通話と判定しない")
        var missing = MeetingSession(title: "欠落", target: "画面")
        missing.duration = 10
        missing.chunks = [MediaChunk(file: "v", kind: "video", start: 0, duration: 10), MediaChunk(file: "s", kind: "system", start: 0, duration: 10, recognized: true)]
        check(missing.coverageWarnings(TimeRange(start: 0, end: 10)).contains(where: { $0.contains("mic") }), "入力バッファがないマイクを正常と表示しない")
        missing.chunks.append(MediaChunk(file: "m", kind: "mic", start: 0.1, duration: 9.9, recognized: true))
        check(missing.coverageWarnings(TimeRange(start: 0, end: 10)).isEmpty, "受信した無音は欠落として扱わない")
        check(!Lifecycle.canExit(starting: false, stopping: true, exporting: false, active: false), "保存停止処理中は終了しない")
        check(!Lifecycle.canExit(starting: false, stopping: false, exporting: true, active: false), "履歴の出力中は終了しない")
        check(!Lifecycle.canExit(starting: true, stopping: false, exporting: false, active: false), "開始処理中は終了しない")
        check(Lifecycle.canExit(starting: false, stopping: false, exporting: false, active: false), "全処理完了後に終了する")
        print("\(checks) checks passed")
    }
}
