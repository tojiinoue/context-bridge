import Foundation

@main struct WatcherTests {
    static func main() throws {
        let watcher = MeetingWatcher()
        var starts = 0, ends = 0
        watcher.onStart = { _ in starts += 1 }; watcher.onEnd = { ends += 1 }
        watcher.enable(true)
        watcher.observe(present: true); watcher.observe(present: true)
        watcher.suppressUntilCallEnds()
        watcher.enable(true); watcher.enable(false); watcher.enable(true)
        for _ in 0..<8 { watcher.observe(present: true) }
        guard starts == 1 else { throw bridgeError("設定の再保存で同一会議が再開された") }
        for _ in 0..<5 { watcher.observe(present: false) }
        watcher.observe(present: true); watcher.observe(present: true)
        guard starts == 2 && ends == 1 else { throw bridgeError("次の会議が開始できない") }
        guard !Lifecycle.canConfigure(starting: true, stopping: false, active: false), !Lifecycle.canConfigure(starting: false, stopping: false, active: true), Lifecycle.canConfigure(starting: false, stopping: false, active: false) else { throw bridgeError("記録開始後に設定を上書きできる") }
        let late = MeetingWatcher()
        var lateStarts = 0
        late.onStart = { _ in lateStarts += 1 }
        late.enable(false)
        late.observe(present: true); late.observe(present: true)
        late.enable(true)
        for _ in 0..<10 { late.observe(present: true) }
        guard lateStarts == 1 else { throw bridgeError("会議中に自動記録を有効にしても開始しない、または重複開始した") }
        late.suppressUntilCallEnds(); late.enable(false); late.enable(true)
        late.observe(present: true)
        guard lateStarts == 1 else { throw bridgeError("途中から有効化した会議の手動停止を忘れた") }

        let ended = MeetingWatcher()
        var staleStarts = 0
        ended.onStart = { _ in staleStarts += 1 }
        ended.enable(false)
        ended.observe(present: true); ended.observe(present: true)
        for _ in 0..<5 { ended.observe(present: false) }
        ended.enable(true)
        guard staleStarts == 0 else { throw bridgeError("終了済み会議を有効化時に開始した") }
        for misses in 1...4 {
            let departing = MeetingWatcher()
            var startsDuringExit = 0
            departing.onStart = { _ in startsDuringExit += 1 }
            departing.enable(false)
            departing.observe(present: true); departing.observe(present: true)
            for _ in 0..<misses { departing.observe(present: false) }
            departing.enable(true)
            guard startsDuringExit == 0 else { throw bridgeError("退出確認待ちのTeamsを有効化時に開始した") }
            departing.observe(present: true)
            guard startsDuringExit == 1 else { throw bridgeError("一時的な検知途切れから復帰しても待機中の開始を届けない") }
        }
        print("PASS: 会議途中の有効化で一度だけ開始、停止抑止と終了済み会議の除外")
        print("PASS: 設定再保存・オフオンでも会議抑止を保持、次会議を検知、録画中の設定保存を拒否")
    }
}
