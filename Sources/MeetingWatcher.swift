import Foundation
import IOKit.pwr_mgt

final class MeetingWatcher {
    var onStart: ((String) -> Void)?
    var onEnd: (() -> Void)?
    private var timer: Timer?
    private var presence = MeetingPresence()
    private var enabled = false
    var inMeeting: Bool { presence.inMeeting }
    func enable(_ enabled: Bool) {
        self.enabled = enabled
        // Continue observing while disabled so suppression ends only with the call.
        if timer == nil { timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.poll() } }
    }
    func suppressUntilCallEnds() { presence.suppressUntilEnd() }
    private func poll() {
        var value: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&value) == kIOReturnSuccess, let raw = value?.takeRetainedValue() else { return }
        let dictionary = raw as NSDictionary
        var calls: Set<String> = []
        for case let assertions as [[String: Any]] in dictionary.allValues {
            for item in assertions {
                guard (item["AssertLevel"] as? NSNumber)?.intValue != 0 else { continue }
                if let process = item["Process Name"] as? String, let name = item["AssertName"] as? String,
                   let call = MeetingSignal.matches(process: process, name: name, type: item["AssertType"] as? String ?? "") { calls.insert(call) }
            }
        }
        // Only Teams native meetings are armed automatically. Browser WebRTC is too broad.
        observe(present: calls.contains("Microsoft Teams"))
    }
    func observe(present: Bool) {
        switch presence.observe(present: present) {
        case .start: if enabled { onStart?("Microsoft Teams") }
        case .end: onEnd?()
        case nil: break
        }
    }
}
