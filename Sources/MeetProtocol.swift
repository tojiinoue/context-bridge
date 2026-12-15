import Foundation

struct MeetEvent: Codable {
    var version: Int
    var session: String
    var meetingCode: String
    var sequence: Int
    var joined: Bool
    var sharing: String
    var sentAt: Double
    var image: String?
    func validate(now: Double) throws {
        guard version == 1, UUID(uuidString: session) != nil,
              meetingCode.range(of: "^[a-z]{3}-[a-z]{4}-[a-z]{3}$", options: .regularExpression) != nil,
              sequence > 0, sequence < 9_000_000_000, sentAt.isFinite, abs(now - sentAt) <= 10,
              ["remote", "local", "unknown"].contains(sharing), (image?.utf8.count ?? 0) <= 700_000,
              image == nil || (joined && sharing != "unknown") else { throw bridgeError("Meet通知の形式・時刻が不正です") }
    }
}

struct MeetPresence {
    enum Event: Equatable { case start(String), end(String) }
    private struct Entry { var sequence: Int; var time: Double; var hits = 0; var misses = 0; var started = false; var suppressed = false; var code: String }
    private var entries: [String: Entry] = [:]
    private var suppressedCodes: [String: Double] = [:]
    func isJoined(_ id: String) -> Bool { entries[id].map { $0.started && $0.misses < 3 } ?? false }
    func canAutomaticallyStart(_ id: String) -> Bool {
        guard let entry = entries[id], entry.started, entry.misses == 0 else { return false }
        return !entry.suppressed && suppressedCodes[entry.code] == nil
    }
    func joinedSession(for code: String, preferring id: String?) -> String? {
        if let id, let entry = entries[id], entry.code == code, entry.started, entry.misses < 3 { return id }
        return entries.filter { $0.value.code == code && $0.value.started && $0.value.misses < 3 }.max { $0.value.time < $1.value.time }?.key
    }
    mutating func suppress(_ id: String) {
        if let entry = entries[id] { entries[id]?.suppressed = true; suppressedCodes[entry.code] = entry.time }
    }
    func canAccept(_ value: MeetEvent) -> Bool {
        if let old = entries[value.session] { return value.sequence > old.sequence && value.meetingCode == old.code }
        return entries.count < 16
    }
    mutating func receive(_ value: MeetEvent, now: Double) -> [Event] {
        if let old = entries[value.session], value.sequence <= old.sequence || value.meetingCode != old.code { return [] }
        if entries[value.session] == nil && entries.count >= 16 { return [] }
        var entry = entries[value.session] ?? Entry(sequence: 0, time: now, code: value.meetingCode)
        entry.sequence = value.sequence; entry.time = now
        entry.suppressed = suppressedCodes[value.meetingCode] != nil
        if entry.suppressed && value.joined { suppressedCodes[value.meetingCode] = now }
        var events: [Event] = []
        if value.joined {
            entry.misses = 0; entry.hits += 1
            if entry.hits >= 2 && !entry.started { entry.started = true; if !entry.suppressed { events.append(.start(value.session)) } }
        } else {
            entry.hits = 0; entry.misses += 1
            if entry.misses >= 3 {
                let wasJoined = entry.started
                if wasJoined { events.append(.end(value.session)) }
                entry.started = false
                let anotherJoined = entries.contains { $0.key != value.session && $0.value.code == value.meetingCode && $0.value.started && $0.value.misses < 3 && now - $0.value.time <= 12 }
                if wasJoined && !anotherJoined { suppressedCodes.removeValue(forKey: value.meetingCode) }
                entry.suppressed = suppressedCodes[value.meetingCode] != nil
            }
        }
        entries[value.session] = entry
        return events
    }
    mutating func expire(now: Double) -> [Event] {
        var result: [Event] = []
        suppressedCodes = suppressedCodes.filter { now - $0.value <= 3600 }
        for (id, entry) in entries where now - entry.time > 12 {
            if entry.started { result.append(.end(id)) }
            entries.removeValue(forKey: id)
        }
        return result
    }
}

struct MeetHTTPRequest { var event: MeetEvent?; var origin: String?; var preflight: Bool }
enum MeetHTTP {
    static let maxBytes = 750_000
    static func parse(_ data: Data, token: String, now: Double) throws -> MeetHTTPRequest? {
        guard data.count <= maxBytes else { throw bridgeError("Meet通知が大きすぎます") }
        guard let split = data.range(of: Data("\r\n\r\n".utf8)) else {
            if data.count > 8192 { throw bridgeError("HTTPヘッダーが長すぎます") }; return nil
        }
        guard split.lowerBound <= 8192, let text = String(data: data[..<split.lowerBound], encoding: .utf8) else { throw bridgeError("HTTPが不正です") }
        let lines = text.components(separatedBy: "\r\n")
        let first = lines[0].split(separator: " ")
        guard first.count == 3, first[1] == "/v1/meet", first[2] == "HTTP/1.1", ["POST", "OPTIONS"].contains(String(first[0])) else { throw bridgeError("HTTP経路が不正です") }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { throw bridgeError("HTTPヘッダーが不正です") }
            let key = line[..<colon].lowercased(), value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard headers[key] == nil else { throw bridgeError("HTTPヘッダーが重複しています") }; headers[key] = value
        }
        guard let host = headers["host"], host.range(of: "^127\\.0\\.0\\.1:[0-9]{1,5}$", options: .regularExpression) != nil,
              headers["transfer-encoding"] == nil else { throw bridgeError("ローカル接続以外は受け付けません") }
        let origin = headers["origin"]
        if let origin, origin.range(of: "^chrome-extension://[a-p]{32}$", options: .regularExpression) == nil { throw bridgeError("拡張以外のOriginは受け付けません") }
        if first[0] == "OPTIONS" {
            guard origin != nil else { throw bridgeError("Originが必要です") }
            return .init(event: nil, origin: origin, preflight: true)
        }
        guard token.count == 64, headers["authorization"] == "Bearer " + token else { throw bridgeError("連携コードが一致しません") }
        guard let raw = headers["content-length"], let length = Int(raw), length > 0, length <= maxBytes - 8192 else { throw bridgeError("本文サイズが不正です") }
        let count = data.count - split.upperBound
        if count < length { return nil }
        guard count == length else { throw bridgeError("余分なHTTPデータがあります") }
        let event = try JSONDecoder().decode(MeetEvent.self, from: Data(data[split.upperBound...]))
        try event.validate(now: now)
        return .init(event: event, origin: origin, preflight: false)
    }
}
