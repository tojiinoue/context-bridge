import Foundation
import AVFoundation

@main struct ExportTests {
    static func main() async throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        var session = MeetingSession(title: "合成メディア検証", target: "生成したカラーバー")
        session.duration = 12; session.state = "stopped"
        session.chunks = [MediaChunk(file: "video.mp4", kind: "video", start: 0, duration: 6), MediaChunk(file: "video.mp4", kind: "video", start: 6, duration: 6), MediaChunk(file: "mic.wav", kind: "mic", start: 0, duration: 12, recognized: true), MediaChunk(file: "system.wav", kind: "system", start: 0, duration: 12)]
        session.utterances = [Utterance(start: 2, end: 4, source: "mic", text: "境界にかかる発言")]
        let result = try await Exporter.export(session: session, range: TimeRange(start: 3, end: 9), source: root, destination: root.appendingPathComponent("exports"))
        let asset = AVURLAsset(url: result.appendingPathComponent("clip.mp4"))
        let duration = try await asset.load(.duration).seconds
        guard abs(duration - 6) < 0.25 else { throw bridgeError("切り出し時間が一致しません: \(duration)") }
        let tracks = try await asset.load(.tracks)
        guard tracks.contains(where: { $0.mediaType == .video }), tracks.contains(where: { $0.mediaType == .audio }) else { throw bridgeError("映像または音声がありません") }
        let transcript = try String(contentsOf: result.appendingPathComponent("transcript.md"), encoding: .utf8)
        guard transcript.contains("境界にかかる発言"), transcript.contains("未完了") else { throw bridgeError("発言または未認識区間の情報がありません") }
        guard FileManager.default.fileExists(atPath: result.appendingPathComponent("frames/frame-01.jpg").path) else { throw bridgeError("代表画像がありません") }
        let prompt = try String(contentsOf: result.appendingPathComponent("request.txt"), encoding: .utf8)
        guard prompt.contains(result.path) else { throw bridgeError("依頼文に資料の場所がありません") }
        print("PASS: 録画セグメントをまたぐ6秒の映像・音声出力、発言境界、未認識表示、代表画像、依頼文")
        print(result.path)
    }
}
