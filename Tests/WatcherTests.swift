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
        print("PASS: 設定再保存・オフオンでも会議抑止を保持、次会議を検知、録画中の設定保存を拒否")
    }
}
