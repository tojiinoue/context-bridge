import Foundation

func timeText(_ seconds: Double) -> String {
    guard seconds.isFinite else { return "--:--" }
    let value = Int(max(0, seconds))
    return String(format: "%02d:%02d", value / 60, value % 60)
}
func bridgeError(_ text: String) -> NSError {
    NSError(domain: "ContextBridge", code: 1, userInfo: [NSLocalizedDescriptionKey: text])
}
struct TimeRange: Codable {
    var start: Double
    var end: Double
    var isValid: Bool { start.isFinite && end.isFinite && start >= 0 && end > start }
    var duration: Double { max(0, end - start) }
    func overlaps(start a: Double, end b: Double) -> Bool { a < end && b > start }
}
struct RangeSelection {
    var range = TimeRange(start: 0, end: 0)
    var recent: Double? = 180
    var followsNow = true
    mutating func preset(_ seconds: Double, duration: Double, live: Bool) {
        recent = seconds; followsNow = live
        range = TimeRange(start: seconds == 0 ? 0 : max(0, duration - seconds), end: duration)
    }
    mutating func update(duration: Double) {
        guard followsNow else { return }
        range.end = duration
        if let recent { range.start = recent == 0 ? 0 : max(0, duration - recent) }
    }
    mutating func freeze() { recent = nil; followsNow = false }
    mutating func earlier() { freeze(); range.start = max(0, range.start - 30) }
}
struct Utterance: Codable {
    var start: Double
    var end: Double
    var source: String
    var text: String
    var speaker: String { source == "mic" ? "自分側マイク" : "相手側・PC音声" }
}
struct MediaChunk: Codable {
    var file: String
    var kind: String
    var start: Double
    var duration: Double
    var end: Double { start + duration }
    var recognized = false
    var recognitionError: String?
}
struct MeetingSession: Codable {
    var id = UUID().uuidString
    var title: String
    var target: String
    var created = Date()
    var duration: Double = 0
    var state = "recording"
    var chunks: [MediaChunk] = []
    var utterances: [Utterance] = []
    var warnings: [String] = []
    var expectedSources: [String] = ["video", "system", "mic"]
    var visualEvents: [VisualEvent]?
    func pendingChunks(_ range: TimeRange) -> [MediaChunk] {
        chunks.filter { $0.kind != "video" && !$0.recognized && range.overlaps(start: $0.start, end: $0.end) }
    }
    func coverageWarnings(_ range: TimeRange) -> [String] {
        expectedSources.compactMap { source in
            let spans = chunks.filter { $0.kind == source && range.overlaps(start: $0.start, end: $0.end) }.sorted { $0.start < $1.start }
            var cursor = range.start; var gaps: [String] = []
            for span in spans {
                if span.start - cursor > 0.5 { gaps.append("\(timeText(cursor))–\(timeText(min(span.start, range.end)))") }
                cursor = max(cursor, min(range.end, span.end))
            }
            if range.end - cursor > 0.5 { gaps.append("\(timeText(cursor))–\(timeText(range.end))") }
            return gaps.isEmpty ? nil : "\(source) の記録がない区間: " + gaps.joined(separator: ", ")
        }
    }
    func selectedUtterances(_ range: TimeRange) -> [Utterance] {
        utterances.filter { range.overlaps(start: $0.start, end: $0.end) }.sorted { $0.start < $1.start }
    }
    func transcriptBody(_ range: TimeRange) -> String {
        selectedUtterances(range)
            .filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .map { "[\(timeText($0.start))–\(timeText($0.end))] \($0.speaker)\n\($0.text)" }
            .joined(separator: "\n\n")
    }
    func transcript(_ range: TimeRange) -> String {
        let body = transcriptBody(range)
        let pending = pendingChunks(range)
        let status = pending.isEmpty ? "" : "\n文字起こしが未完了の音声区間: " + pending.map { "\($0.kind) \(timeText($0.start))–\(timeText($0.end))" }.joined(separator: ", ") + "\n"
        return "# \(title)\n\n区間: \(timeText(range.start))–\(timeText(range.end))（会議開始から）\n録画対象: \(target)\n\n音声認識は誤りを含む場合があります。発話が選択境界をまたぐ場合は発話全体を含めています。\n\(status)\n" + coverageWarnings(range).joined(separator: "\n") + "\n\n" + visualSummary(range) + "\n\n" + (body.isEmpty ? "この区間の認識済み発言はありません。" : body) + "\n"
    }
    func visualSummary(_ range: TimeRange) -> String {
        guard let events = visualEvents, !events.isEmpty else { return "" }
        let prior = events.last(where: { $0.time <= range.start })
        let selected = (prior.map { [$0] } ?? []) + events.filter { $0.time > range.start && $0.time < range.end }
        return "共有映像の状態（会議開始からの時刻）\n" + selected.map { "- [\(timeText($0.time))] \($0.message)" }.joined(separator: "\n")
    }
}
struct VisualEvent: Codable {
    var time: Double
    var kind: String
    var message: String
}
final class SessionStore {
    let root: URL
    init(root: URL) { self.root = root }
    func directory(_ session: MeetingSession) -> URL { root.appendingPathComponent(session.id, isDirectory: true) }
    func create(title: String, target: String) throws -> MeetingSession {
        let session = MeetingSession(title: title, target: target)
        try FileManager.default.createDirectory(at: directory(session).appendingPathComponent("media"), withIntermediateDirectories: true)
        try save(session); return session
    }
    func save(_ session: MeetingSession) throws {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(session).write(to: directory(session).appendingPathComponent("session.json"), options: .atomic)
    }
    func loadSessions() throws -> [MeetingSession] {
        guard FileManager.default.fileExists(atPath: root.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).compactMap { folder in
            guard let data = try? Data(contentsOf: folder.appendingPathComponent("session.json")),
                  var session = try? JSONDecoder().decode(MeetingSession.self, from: data),
                  UUID(uuidString: session.id) != nil, folder.lastPathComponent == session.id else { return nil }
            if session.state == "recording" { session.state = "interrupted" }
            return session
        }.sorted { $0.created > $1.created }
    }
}
enum MeetingSignal {
    // Detection keywords checked against Meeting Transcriber PowerAssertionDetector,
    // commit 0a79bbe23c92f7ef5fd909862f4a9b2ddeec10dd (see THIRD_PARTY.md).
    static func matches(process: String, name: String, type: String) -> String? {
        let lower = name.lowercased()
        let teams = ["MSTeams", "Microsoft Teams", "Microsoft Teams WebView", "Microsoft Teams (work or school)"]
        if teams.contains(process) { return lower.contains("call in progress") ? "Microsoft Teams" : nil }
        if process == "zoom.us" {
            let displaySleep = ["PreventUserIdleDisplaySleep", "NoDisplaySleepAssertion"].contains(type)
            return lower.contains("zoom meeting") || lower.contains("call in progress") || (displaySleep && lower == "describe activity type") ? "Zoom" : nil
        }
        if ["Webex", "Cisco Webex Meetings", "Meeting Center"].contains(process) {
            return lower.contains("on a call") ? "Webex" : nil
        }
        if ["Google Chrome", "Microsoft Edge", "Brave Browser", "Arc", "Chromium"].contains(process), lower.contains("webrtc has active peerconnections") { return process }
        return nil
    }
}
enum Lifecycle {
    static func canConfigure(starting: Bool, stopping: Bool, active: Bool) -> Bool { !starting && !stopping && !active }
    static func canExit(starting: Bool, stopping: Bool, exporting: Bool, active: Bool) -> Bool {
        !starting && !stopping && !exporting && !active
    }
}
enum AudioHealth {
    static func label(enabled: Bool, age: Double, elapsed: Double, level: Float) -> String {
        guard enabled else { return "オフ" }
        if age > 5 { return elapsed < 5 ? "準備中" : "未受信" }
        return level > 0.003 ? "●" : "静音"
    }
}
enum WhisperResult {
    static func parse(_ data: Data, chunkStart: Double, chunkDuration: Double, source: String) throws -> [Utterance] {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rows = object["transcription"] as? [[String: Any]] else { throw bridgeError("文字起こしの結果を読めませんでした") }
        return rows.compactMap { row in
            guard let offsets = row["offsets"] as? [String: Any],
                  let a = offsets["from"] as? Double, let b = offsets["to"] as? Double,
                  let raw = row["text"] as? String else { return nil }
            let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let start = max(0, min(chunkDuration, a / 1000)), end = max(0, min(chunkDuration, b / 1000))
            guard !text.isEmpty, end > start else { return nil }
            return Utterance(start: chunkStart + start, end: chunkStart + end, source: source, text: text)
        }
    }
}
