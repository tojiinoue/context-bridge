import Foundation
import Network
import Security

final class MeetServer: @unchecked Sendable {
    private let queue = DispatchQueue(label: "contextbridge.meet-http")
    private var listener: NWListener?
    private var connections: [UUID: NWConnection] = [:]
    let token: String
    let requestedPort: UInt16
    var onEvent: (@Sendable (MeetEvent) async -> Bool)?
    var onStatus: (@Sendable (String, UInt16?) -> Void)?
    init(token: String, port: UInt16 = 57407) { self.token = token; requestedPort = port }
    static func pairingToken(defaults: UserDefaults = .standard) -> String {
        if let value = defaults.string(forKey: "meetPairingToken"), value.count == 64 { return value }
        var bytes = [UInt8](repeating: 0, count: 32)
        precondition(SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess)
        let value = bytes.map { String(format: "%02x", $0) }.joined()
        defaults.set(value, forKey: "meetPairingToken"); return value
    }
    func start() {
        queue.async {
            guard self.listener == nil else { return }
            do {
                let params = NWParameters.tcp
                params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: self.requestedPort)!)
                let listener = try NWListener(using: params)
                self.listener = listener
                listener.stateUpdateHandler = { [weak self, weak listener] state in
                    guard let self else { return }
                    if case .ready = state { self.onStatus?("Meet拡張の接続待ち", listener?.port?.rawValue) }
                    if case .failed = state { self.onStatus?("Meet連携を起動できません。別のContext Bridgeを終了してください。", nil) }
                }
                listener.newConnectionHandler = { [weak self] in self?.accept($0) }
                listener.start(queue: self.queue)
            } catch { self.onStatus?("Meet連携を起動できません: \(error.localizedDescription)", nil) }
        }
    }
    func stop() {
        queue.async { self.listener?.cancel(); self.listener = nil; self.connections.values.forEach { $0.cancel() }; self.connections.removeAll() }
    }
    private func accept(_ connection: NWConnection) {
        guard connections.count < 8 else { connection.cancel(); return }
        let id = UUID(); connections[id] = connection
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 5) { [weak self] in self?.finish(id) }
        receive(connection, id: id, buffer: Data())
    }
    private func finish(_ id: UUID) { connections.removeValue(forKey: id)?.cancel() }
    private func receive(_ connection: NWConnection, id: UUID, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, complete, error in
            guard let self, self.connections[id] != nil else { return }
            let bytes = buffer + (data ?? Data())
            do {
                if let request = try MeetHTTP.parse(bytes, token: self.token, now: Date().timeIntervalSince1970) {
                    if request.preflight { self.reply(connection, id: id, status: 204, body: "", origin: request.origin); return }
                    guard let event = request.event else { self.finish(id); return }
                    Task {
                        let allowed = await self.onEvent?(event) ?? false
                        self.queue.async { self.reply(connection, id: id, status: 200, body: "{\"ok\":true,\"captureImages\":\(allowed)}", origin: request.origin) }
                    }
                } else if complete || error != nil { self.finish(id) }
                else { self.receive(connection, id: id, buffer: bytes) }
            } catch { self.reply(connection, id: id, status: 400, body: "{\"ok\":false}", origin: nil) }
        }
    }
    private func reply(_ connection: NWConnection, id: UUID, status: Int, body: String, origin: String?) {
        guard connections[id] != nil else { return }
        let cors = origin.map { "Access-Control-Allow-Origin: \($0)\r\nAccess-Control-Allow-Methods: POST, OPTIONS\r\nAccess-Control-Allow-Headers: authorization, content-type\r\n" } ?? ""
        let response = "HTTP/1.1 \(status) \(status == 200 ? "OK" : status == 204 ? "No Content" : "Bad Request")\r\nContent-Type: application/json\r\nCache-Control: no-store\r\nConnection: close\r\n\(cors)Content-Length: \(body.utf8.count)\r\n\r\n\(body)"
        connection.send(content: Data(response.utf8), completion: .contentProcessed { [weak self] _ in self?.finish(id) })
    }
}
