import Foundation
import CoreGraphics

@main struct AutomationTests {
    static func main() throws {
        func check(_ value: @autoclosure () -> Bool, _ text: String) {
            guard value() else { fputs("FAIL: \(text)\n", stderr); exit(1) }
            print("PASS: \(text)")
        }
        let defaults = UserDefaults(suiteName: "test.contextbridge.\(UUID().uuidString)")!
        var prefs = AutomationPreferences(defaults: defaults)
        check(!prefs.isArmed, "初回設定前は自動録画しない")
        prefs.setupComplete = true; prefs.enabled = true; prefs.save(to: defaults)
        check(AutomationPreferences(defaults: defaults).isArmed, "アプリを開き直しても自動待機を保持")
        prefs.enabled = false; prefs.save(to: defaults)
        check(!AutomationPreferences(defaults: defaults).isArmed, "オフ設定も保持")
        var presence = MeetingPresence()
        check(presence.observe(present: true) == nil, "一瞬の会議シグナルでは開始しない")
        check(presence.observe(present: true) == .start, "継続した会議シグナルで一度開始")
        check(presence.observe(present: true) == nil, "同じ会議を重複開始しない")
        presence.suppressUntilEnd()
        for _ in 0..<8 { check(presence.observe(present: true) == nil, "手動停止後は同一会議を再開しない") }
        for _ in 0..<4 { check(presence.observe(present: false) == nil, "瞬断では会議を終了しない") }
        check(presence.observe(present: false) == .end, "会議の終了で抑止を解除")
        _ = presence.observe(present: true)
        check(presence.observe(present: true) == .start, "次の会議は自動開始できる")

        // Synthetic accessibility observations; these are NOT a captured Teams UI fixture.
        let meeting = ShareWindow(id: 10, processID: 100, title: "会議", frame: CGRect(x: 100, y: 50, width: 1000, height: 700))
        let slides = ShareWindow(id: 20, processID: 200, title: "テスト資料", frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        let remote = ShareElement(windowID: 10, role: "AXGroup", label: "共有コンテンツ", frame: CGRect(x: 200, y: 150, width: 800, height: 450))
        let leave = ShareElement(windowID: 10, role: "AXButton", label: "退出", frame: .zero)
        let incoming = SharedScreenResolver.resolve(elements: [remote, leave], windows: [meeting, slides])
        check(SharedScreenResolver.resolve(elements: [remote], windows: [meeting]).selection == nil, "通常チャットの共有ラベルだけでは収録しない")
        check(incoming.selection?.windowID == 10 && incoming.kind == .remote, "相手の共有領域を選び他アプリを含めない")
        var resized = meeting; resized.frame.size.width += 200
        check(incoming.selection?.matches(window: resized) == false, "観察後にサイズが変わった窓へ古い切抜き位置を適用しない")
        check(incoming.selection?.normalizedRect == CGRect(x: 0.1, y: 1.0/7.0, width: 0.8, height: 450.0/700), "画面移動と倍率に依存しない相対領域へ変換")
        let stop = ShareElement(windowID: 10, role: "AXButton", label: "共有を停止", frame: .zero)
        let own = ShareElement(windowID: 10, role: "AXStaticText", label: "共有中: テスト資料", frame: .zero)
        let outgoing = SharedScreenResolver.resolve(elements: [stop, own, remote], windows: [meeting, slides])
        check(outgoing.selection == nil && outgoing.kind == .unknown, "共有元の同名窓だけでは別アプリの収録を許可しない")
        let duplicate = ShareWindow(id: 30, processID: 300, title: "テスト資料", frame: slides.frame)
        check(SharedScreenResolver.resolve(elements: [stop, own], windows: [meeting, slides, duplicate]).selection == nil, "同名の共有元が複数なら推測しない")
        check(SharedScreenResolver.resolve(elements: [stop, remote], windows: [meeting]).selection == nil, "自分の共有元不明時に相手の古い領域を使わない")
        check(SharedScreenResolver.resolve(elements: [remote], windows: []).selection == nil, "対象消失時に画面全体へ広げない")
        let button = ShareElement(windowID: 10, role: "AXButton", label: "Screen sharing", frame: remote.frame)
        check(SharedScreenResolver.resolve(elements: [button], windows: [meeting]).selection == nil, "共有ボタンを共有映像と誤認しない")
        let outside = ShareElement(windowID: 10, role: "AXGroup", label: "共有コンテンツ", frame: CGRect(x: 0, y: 0, width: 900, height: 500))
        check(SharedScreenResolver.resolve(elements: [outside], windows: [meeting]).selection == nil, "ウィンドウ外の領域を拒否")
        check(SharedScreenResolver.resolve(elements: [], windows: [meeting]).kind == .unknown, "情報がない状態を共有なしと断定しない")

        var gate = ShareStability()
        check(gate.accept(incoming.selection) == nil, "切り替えの途中の領域を即座に録画しない")
        check(gate.accept(incoming.selection) == incoming.selection, "同じ領域を連続確認して録画")
        let simulatedLocal = SharedScreenSelection(windowID: 20, processID: 200, normalizedRect: CGRect(x: 0, y: 0, width: 1, height: 1), kind: .local)
        check(gate.accept(simulatedLocal) == nil, "仮想の共有元切り替え時は古い対象を直ちに解除")
        check(gate.accept(simulatedLocal) == simulatedLocal, "直接指定された仮想対象も再確認")
        check(gate.accept(nil) == nil, "共有終了または判別不能で映像を解除")
        print("PASS: 仮想会議の開始→相手共有→自分共有→対象不明→終了。Teams実機検証ではありません。")
    }
}
