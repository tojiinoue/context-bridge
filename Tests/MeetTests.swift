import Foundation

@main struct MeetTests {
    static func main() throws {
        func check(_ value: @autoclosure () -> Bool, _ message: String) throws { if !value() { throw bridgeError(message) } }
        let token = String(repeating: "a", count: 64)
        let id = "12345678-1234-1234-1234-123456789abc"
        func event(_ sequence: Int, _ joined: Bool = true, _ session: String = id) -> MeetEvent {
            MeetEvent(version: 1, session: session, meetingCode: "abc-defg-hij", sequence: sequence, joined: joined, sharing: "unknown", sentAt: 1000 + Double(sequence), image: nil)
        }
        var presence = MeetPresence()
        try check(presence.receive(event(1), now: 1).isEmpty, "一回の検知で開始した")
        try check(presence.receive(event(2), now: 2) == [.start(id)], "連続参加で開始しない")
        presence.suppress(id)
        try check(presence.receive(event(3), now: 3).isEmpty, "手動停止した会議を再開")
        try check(presence.receive(event(2), now: 4).isEmpty, "古い順序を受信")
        _ = presence.receive(event(4, false), now: 5); _ = presence.receive(event(5, false), now: 6)
        try check(presence.receive(event(6, false), now: 7) == [.end(id)], "退出を認識しない")
        _ = presence.receive(event(7), now: 8)
        try check(presence.receive(event(8), now: 9) == [.start(id)], "再参加できない")
        try check(presence.expire(now: 22) == [.end(id)], "通信断で止まらない")
        var paused = MeetPresence()
        _ = paused.receive(event(1), now: 1); _ = paused.receive(event(2), now: 2); paused.suppress(id)
        _ = paused.expire(now: 20)
        let reloaded = "22345678-1234-1234-1234-123456789abc"
        _ = paused.receive(event(1, true, reloaded), now: 21)
        try check(paused.receive(event(2, true, reloaded), now: 22).isEmpty, "通信断・タブ再読み込みで手動停止を忘れた")
        var waiting = MeetPresence()
        _ = waiting.receive(event(1), now: 1); _ = waiting.receive(event(2), now: 2); waiting.suppress(id)
        for n in 1...3 { _ = waiting.receive(event(n, false, reloaded), now: Double(n + 2)) }
        _ = waiting.receive(event(4, true, reloaded), now: 6)
        try check(waiting.receive(event(5, true, reloaded), now: 7).isEmpty, "別タブの参加前画面が手動停止を解除")
        var reload = MeetPresence()
        _ = reload.receive(event(1), now: 1); _ = reload.receive(event(2), now: 2)
        _ = reload.receive(event(1, true, reloaded), now: 4); _ = reload.receive(event(2, true, reloaded), now: 5)
        _ = reload.receive(event(3, true, reloaded), now: 13); _ = reload.expire(now: 15)
        try check(reload.joinedSession(for: "abc-defg-hij", preferring: id) == reloaded, "再読み込み後の同じ会議へ継続できない")
        let body = try JSONEncoder().encode(event(1))
        let req = "POST /v1/meet HTTP/1.1\r\nHost: 127.0.0.1:57407\r\nAuthorization: Bearer \(token)\r\nContent-Length: \(body.count)\r\n\r\n"
        let parsed = try MeetHTTP.parse(Data(req.utf8) + body, token: token, now: 1001)
        try check(parsed?.event?.session == id, "認証付きJSONが通らない")
        for bad in [req.replacingOccurrences(of: token, with: "wrong"), req.replacingOccurrences(of: "127.0.0.1:57407", with: "evil.example"), req.replacingOccurrences(of: "POST", with: "GET")] {
            do { _ = try MeetHTTP.parse(Data(bad.utf8) + body, token: token, now: 1001); throw bridgeError("不正HTTPを許可") } catch let e as NSError where e.localizedDescription == "不正HTTPを許可" { throw e } catch { }
        }
        do { _ = try MeetHTTP.parse(Data(req.utf8) + body, token: token, now: 1020); throw bridgeError("古い通知を許可") } catch let e as NSError where e.localizedDescription == "古い通知を許可" { throw e } catch { }
        let partial = try MeetHTTP.parse(Data(req.utf8), token: token, now: 1001)
        try check(partial == nil, "分割HTTPを途中で処理")
        let defaults = UserDefaults(suiteName: "meet-tests-\(UUID().uuidString)")!
        defaults.set(true, forKey: "automaticSetupComplete"); defaults.set(true, forKey: "automaticTeamsEnabled")
        try check(!AutomationPreferences(defaults: defaults).meetArmed, "旧ユーザーのChrome収録を勝手に有効化")
        print("PASS: Meet参加・退出・抑止・再参加・通信断、HTTP認証/host/期限/分割、旧設定互換")
    }
}
