import Foundation

final class ProcessControl {
    private let lock = NSLock()
    private var process: Process?
    private var cancelled = false
    func launch(_ candidate: Process) throws {
        lock.lock(); defer { lock.unlock() }
        guard !cancelled else { throw bridgeError("文字起こしは次の起動時に再開します") }
        try candidate.run(); process = candidate
    }
    func clear(_ candidate: Process) { lock.lock(); defer { lock.unlock() }; if process === candidate { process = nil } }
    func cancel() { lock.lock(); defer { lock.unlock() }; cancelled = true; if let process, process.isRunning { process.terminate() } }
}
enum CommandRunner {
    static func run(_ executable: URL, _ arguments: [String], log: URL, timeout: TimeInterval = 120, control: ProcessControl? = nil) throws {
        FileManager.default.createFile(atPath: log.path, contents: nil)
        let handle = try FileHandle(forWritingTo: log); defer { try? handle.close() }
        let process = Process(); process.executableURL = executable; process.arguments = arguments
        process.standardOutput = handle; process.standardError = handle
        if let control { try control.launch(process) } else { try process.run() }
        defer { control?.clear(process) }
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning {
            if Date() >= deadline {
                process.terminate()
                for _ in 0..<20 { if !process.isRunning { break }; Thread.sleep(forTimeInterval: 0.05) }
                if process.isRunning { kill(process.processIdentifier, SIGKILL) }
                process.waitUntilExit()
                throw bridgeError("処理が時間内に完了しませんでした。ログ: \(log.path)")
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        guard process.terminationStatus == 0 else { throw bridgeError("\(executable.lastPathComponent) が終了コード\(process.terminationStatus)で停止しました。ログ: \(log.path)") }
    }
}
final class Transcriber {
    let executable: URL
    let model: URL
    private let queue = DispatchQueue(label: "contextbridge.transcribe", qos: .utility)
    private(set) var pending = 0
    private var scheduled: Set<String> = []
    private let control = ProcessControl()
    var onResult: ((String, String, [Utterance], String?) -> Void)?
    init(executable: URL, model: URL) { self.executable = executable; self.model = model }
    var isReady: Bool { FileManager.default.isExecutableFile(atPath: executable.path) && FileManager.default.fileExists(atPath: model.path) }
    func cancel() { control.cancel() }
    // Enqueue and completion run on the main thread; inference uses one serial worker.
    func enqueue(session: MeetingSession, chunk: MediaChunk, directory: URL) {
        let key = session.id + "/" + chunk.file
        guard chunk.kind != "video", !chunk.recognized, !scheduled.contains(key) else { return }
        scheduled.insert(key); pending += 1
        queue.async {
            var words: [Utterance] = []; var errorText: String?
            do { words = try self.recognize(chunk, directory: directory) }
            catch { errorText = error.localizedDescription }
            DispatchQueue.main.async {
                self.pending -= 1; self.scheduled.remove(key)
                self.onResult?(session.id, chunk.file, words, errorText)
            }
        }
    }
    func recognize(_ chunk: MediaChunk, directory: URL) throws -> [Utterance] {
        let scratch = directory.appendingPathComponent("recognition", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        let prefix = scratch.appendingPathComponent(URL(fileURLWithPath: chunk.file).deletingPathExtension().lastPathComponent)
        let wav = prefix.appendingPathExtension("wav"), log = prefix.appendingPathExtension("log")
        defer { try? FileManager.default.removeItem(at: wav) }
        try AudioConversion.makeWhisperWAV(from: directory.appendingPathComponent(chunk.file), to: wav)
        try? FileManager.default.removeItem(at: prefix.appendingPathExtension("json"))
        try CommandRunner.run(executable, ["-m", model.path, "-f", wav.path, "-l", "ja", "-oj", "-of", prefix.path, "-t", "4", "-bs", "1", "-bo", "1", "-sns", "-nf"], log: log, control: control)
        return try WhisperResult.parse(Data(contentsOf: prefix.appendingPathExtension("json")), chunkStart: chunk.start, chunkDuration: chunk.duration, source: chunk.kind)
    }
}
