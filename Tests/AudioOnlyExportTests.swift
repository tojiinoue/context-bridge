import Foundation
import AVFoundation

@main struct AudioOnlyExportTests {
    static func main() async throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        var session = MeetingSession(title: "共有なしの仮想会議", target: "Teams音声")
        session.duration = 12; session.state = "stopped"; session.expectedSources = ["system", "mic"]
        session.chunks = [MediaChunk(file: "mic.wav", kind: "mic", start: 0, duration: 12, recognized: true), MediaChunk(file: "system.wav", kind: "system", start: 0, duration: 12, recognized: true)]
        session.utterances = [Utterance(start: 4, end: 6, source: "system", text: "共有なしでも資料を渡せる")]
        do {
            let result = try await Exporter.export(session: session, range: TimeRange(start: 3, end: 9), source: root, destination: root.appendingPathComponent("audio-exports"))
            let asset = AVURLAsset(url: result.appendingPathComponent("audio.m4a"))
            let duration = try await asset.load(.duration).seconds
            guard abs(duration - 6) < 0.1 else { throw bridgeError("音声区間の時間不一致") }
            let tracks = try await asset.load(.tracks)
            guard tracks.contains(where: { $0.mediaType == .audio }), !tracks.contains(where: { $0.mediaType == .video }) else { throw bridgeError("音声のみのトラック不正") }
            let prompt = try String(contentsOf: result.appendingPathComponent("request.txt"), encoding: .utf8)
            guard prompt.contains("audio.m4a"), !prompt.contains("clip.mp4"), !FileManager.default.fileExists(atPath: result.appendingPathComponent("clip.mp4").path) else { throw bridgeError("存在しない映像を案内しています") }
            let transcript = try String(contentsOf: result.appendingPathComponent("transcript.md"), encoding: .utf8)
            guard transcript.contains("共有なしでも資料を渡せる") else { throw bridgeError("発言が欠落") }
            print("PASS: 共有映像なしでも6秒の音声・文字起こし・依頼文を出力")
        } catch { fputs("FAIL: \(error.localizedDescription)\n", stderr); exit(1) }
    }
}
