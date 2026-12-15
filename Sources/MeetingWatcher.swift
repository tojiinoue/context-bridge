import Foundation
import IOKit.pwr_mgt

final class MeetingWatcher {
    var onStart: ((String) -> Void)?
    var onEnd: (() -> Void)?
    private var timer: Timer?
    private var presence = MeetingPresence()
    private var enabled = false
    private var pendingStart = false
    private var latestPresent = false
    var inMeeting: Bool { presence.inMeeting }
    func enable(_ enabled: Bool) {
        self.enabled = enabled
        deliverPendingStart()
        // Continue observing while disabled so suppression ends only with the call.
        if timer == nil { timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.poll() } }
    }
    func suppressUntilCallEnds() { presence.suppressUntilEnd(); pendingStart = false }
    private func deliverPendingStart() {
        guard enabled, pendingStart, presence.inMeeting, latestPresent else { return }
        pendingStart = false
        onStart?("Microsoft Teams")
    }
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
        latestPresent = present
        switch presence.observe(present: present) {
        case .start: pendingStart = true
        case .end: pendingStart = false; onEnd?()
        case nil: break
        }
        deliverPendingStart()
    }
}
