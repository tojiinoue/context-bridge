import Foundation
import CoreGraphics

struct AutomationPreferences {
    var setupComplete: Bool
    var enabled: Bool
    var meetEnabled: Bool
    var meetArmed: Bool { setupComplete && meetEnabled }
    var isArmed: Bool { setupComplete && enabled }
    init(defaults: UserDefaults = .standard) {
        setupComplete = defaults.bool(forKey: "automaticSetupComplete")
        meetEnabled = defaults.bool(forKey: "automaticMeetEnabled")
        enabled = defaults.object(forKey: "automaticTeamsEnabled") as? Bool ?? true
    }
    func save(to defaults: UserDefaults = .standard) {
        defaults.set(meetEnabled, forKey: "automaticMeetEnabled")
        defaults.set(setupComplete, forKey: "automaticSetupComplete")
        defaults.set(enabled, forKey: "automaticTeamsEnabled")
    }
}

struct MeetingPresence {
    enum Event { case start, end }
    private(set) var inMeeting = false
    private var hits = 0, misses = 0
    private var suppressed = false
    mutating func suppressUntilEnd() { suppressed = true }
    mutating func observe(present: Bool) -> Event? {
        if present {
            misses = 0; hits += 1
            if !inMeeting && hits >= 2 {
                inMeeting = true
                return suppressed ? nil : .start
            }
        } else {
            hits = 0; misses += 1
            if misses >= 5 {
                let ended = inMeeting
                inMeeting = false; suppressed = false
                return ended ? .end : nil
            }
        }
        return nil
    }
}

enum ShareKind: String { case remote, local, none, unknown }
struct ShareWindow {
    var id: UInt32
    var processID: Int32
    var title: String
    var frame: CGRect
}
struct ShareElement {
    var windowID: UInt32
    var role: String
    var label: String
    var frame: CGRect
}
struct SharedScreenSelection: Equatable {
    var windowID: UInt32
    var processID: Int32
    // Top-left origin, normalized to the complete window bounds.
    var normalizedRect: CGRect
    var kind: ShareKind
    var observedWindowFrame: CGRect? = nil
    func matches(window: ShareWindow) -> Bool {
        window.id == windowID && window.processID == processID && observedWindowFrame == window.frame
    }
}
struct ShareObservation {
    var kind: ShareKind
    var selection: SharedScreenSelection?
    var message: String
    static func unknown(_ message: String) -> Self { .init(kind: .unknown, selection: nil, message: message) }
}

enum SharedScreenResolver {
    // Conservative, experimental semantic adapter. These are NOT verified Teams selectors.
    // Never fall back to a window merely because it is large or in the foreground.
    static func resolve(elements: [ShareElement], windows: [ShareWindow]) -> ShareObservation {
        let stops: Set<String> = ["共有を停止", "共有の停止", "Stop sharing", "Stop presenting"]
        let isLocal = elements.contains { $0.role == "AXButton" && stops.contains($0.label) }
        if isLocal {
            // A matching title is not a source identity: the real shared window may
            // be minimized/off-space while another application has the same title.
            return .unknown("自分の共有元IDは未対応 · 音声のみ記録中")
        }
        let labels: Set<String> = ["共有コンテンツ", "共有画面", "Shared content", "Screen sharing", "Shared screen", "Incoming screen share"]
        let roles: Set<String> = ["AXGroup", "AXScrollArea"]
        let leaveLabels: Set<String> = ["退出", "退出する", "通話を終了", "Leave", "Hang up"]
        let meetingWindows = Set(elements.filter { $0.role == "AXButton" && leaveLabels.contains($0.label) }.map(\.windowID))
        var candidates: [SharedScreenSelection] = []
        for element in elements where meetingWindows.contains(element.windowID) && roles.contains(element.role) && labels.contains(element.label) {
            guard let window = windows.first(where: { $0.id == element.windowID }), valid(window.frame), valid(element.frame), window.frame.contains(element.frame), element.frame.width >= 240, element.frame.height >= 120 else { continue }
            let rect = CGRect(x: (element.frame.minX - window.frame.minX) / window.frame.width,
                              y: (element.frame.minY - window.frame.minY) / window.frame.height,
                              width: element.frame.width / window.frame.width, height: element.frame.height / window.frame.height)
            let value = SharedScreenSelection(windowID: window.id, processID: window.processID, normalizedRect: rect, kind: .remote, observedWindowFrame: window.frame)
            if !candidates.contains(value) { candidates.append(value) }
        }
        guard candidates.count == 1 else { return .unknown("共有画面を確認できません · 音声は記録中") }
        return .init(kind: .remote, selection: candidates[0], message: "相手の共有画面")
    }
    static func valid(_ rect: CGRect) -> Bool {
        [rect.minX, rect.minY, rect.width, rect.height].allSatisfy(\.isFinite) && rect.width > 0 && rect.height > 0
    }
}

struct ShareStability {
    private var previous: SharedScreenSelection?
    mutating func accept(_ candidate: SharedScreenSelection?) -> SharedScreenSelection? {
        defer { previous = candidate }
        return candidate == previous ? candidate : nil
    }
}

struct TeamsWindowCandidate {
    let id: UInt32
    let processID: Int32
    let bundleID: String
    let title: String
    let frame: CGRect
    let layer: Int
}
enum TeamsWindowSelector {
    static func candidates(_ windows: [TeamsWindowCandidate]) -> [TeamsWindowCandidate] {
        windows.filter {
            ["com.microsoft.teams2", "com.microsoft.teams"].contains($0.bundleID)
                && $0.layer == 0 && SharedScreenResolver.valid($0.frame)
                && $0.frame.width >= 320 && $0.frame.height >= 180
        }
    }
    static func automaticChoice(_ windows: [TeamsWindowCandidate]) -> TeamsWindowCandidate? { windows.count == 1 ? windows[0] : nil }
}
