import AppKit
import ApplicationServices
import ScreenCaptureKit

// Experimental adapter: real Teams AX labels still need validation on a test meeting.
// A missing/ambiguous label never grants permission to capture a whole Teams window.
@MainActor final class SharedScreenObserver {
    private var task: Task<Void, Never>?
    private var generation = 0
    var onObservation: ((ShareObservation, Double) async -> Void)?
    func start() {
        stop(); let generation = self.generation
        task = Task { [weak self] in
            var stability = ShareStability()
            while !Task.isCancelled {
                guard let self, self.generation == generation else { return }
                let stamp = ProcessInfo.processInfo.systemUptime
                var observation = await Self.observe()
                guard !Task.isCancelled, self.generation == generation else { return }
                if ProcessInfo.processInfo.systemUptime - stamp > 1.5 { observation = .unknown("共有の確認が遅れています · 音声は記録中") }
                if let candidate = observation.selection, stability.accept(candidate) == nil {
                    observation = .unknown("共有の切り替わりを確認中 · 音声は記録中")
                } else if observation.selection == nil { _ = stability.accept(nil) }
                await self.onObservation?(observation, stamp)
                try? await Task.sleep(nanoseconds: 700_000_000)
            }
        }
    }
    func stop() { generation += 1; task?.cancel(); task = nil }
    static func observe() async -> ShareObservation {
        guard AXIsProcessTrusted() else { return .unknown("共有追従にはアクセシビリティの許可が必要 · 音声は記録中") }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            let teams = content.applications.filter { ["com.microsoft.teams2", "com.microsoft.teams"].contains($0.bundleIdentifier) }
            let windows = content.windows.compactMap { window -> ShareWindow? in
                guard let owner = window.owningApplication else { return nil }
                return .init(id: window.windowID, processID: owner.processID, title: window.title ?? "", frame: window.frame)
            }
            let pids = teams.map(\.processID)
            return await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    let elements = AXSharedSnapshot.read(processIDs: pids, windows: windows)
                    continuation.resume(returning: SharedScreenResolver.resolve(elements: elements, windows: windows))
                }
            }
        } catch { return .unknown("共有画面の確認に失敗 · 音声は記録中") }
    }
}

enum AXSharedSnapshot {
    static func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var result: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &result) == .success ? result : nil
    }
    static func frame(_ element: AXUIElement) -> CGRect? {
        guard let position = value(element, kAXPositionAttribute), CFGetTypeID(position) == AXValueGetTypeID(),
              let size = value(element, kAXSizeAttribute), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var p = CGPoint.zero, s = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &p), AXValueGetValue(size as! AXValue, .cgSize, &s) else { return nil }
        return CGRect(origin: p, size: s)
    }
    static func read(processIDs: [pid_t], windows: [ShareWindow]) -> [ShareElement] {
        let deadline = ProcessInfo.processInfo.systemUptime + 0.4
        var result: [ShareElement] = [], count = 0
        for pid in processIDs {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.05)
            guard let axWindows = value(app, kAXWindowsAttribute) as? [AXUIElement] else { continue }
            for window in axWindows {
                guard let bounds = frame(window) else { continue }
                let matching = windows.filter { $0.processID == pid && abs($0.frame.minX - bounds.minX) < 2 && abs($0.frame.minY - bounds.minY) < 2 && abs($0.frame.width - bounds.width) < 2 && abs($0.frame.height - bounds.height) < 2 }
                guard matching.count == 1, let id = matching.first?.id else { continue }
                var pending: [(AXUIElement, Int)] = [(window, 0)]
                while let (element, depth) = pending.popLast() {
                    count += 1
                    guard count <= 1800, ProcessInfo.processInfo.systemUptime < deadline else { return [] }
                    if (value(element, kAXHiddenAttribute) as? Bool) == true { continue }
                    let role = value(element, kAXRoleAttribute) as? String ?? ""
                    let labels = [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute].compactMap { value(element, $0) as? String }.filter { !$0.isEmpty && $0.count <= 300 }
                    if let rect = frame(element) {
                        for label in Set(labels) { result.append(.init(windowID: id, role: role, label: label, frame: rect)) }
                    }
                    if depth < 14, let children = value(element, kAXChildrenAttribute) as? [AXUIElement] { pending += children.prefix(400).reversed().map { ($0, depth + 1) } }
                }
            }
        }
        return result
    }
}
