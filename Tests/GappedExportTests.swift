import Foundation
import AVFoundation
import AppKit

@main struct GappedExportTests {
    static func main() async throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        var session = MeetingSession(title: "共有切り替えの仮想会議", target: "合成カラーバーと音声")
        session.duration = 12; session.state = "stopped"; session.expectedSources = ["mic", "system"]
        session.visualEvents = [.init(time: 0, kind: "unknown", message: "共有不明"), .init(time: 2, kind: "remote", message: "相手の共有"), .init(time: 4, kind: "unknown", message: "切替中"), .init(time: 7, kind: "local", message: "自分の共有"), .init(time: 9, kind: "unknown", message: "共有終了を確認できません")]
        session.chunks = [MediaChunk(file: "video.mp4", kind: "video", start: 2, duration: 2), MediaChunk(file: "video.mp4", kind: "video", start: 7, duration: 2), MediaChunk(file: "mic.wav", kind: "mic", start: 0, duration: 12, recognized: true), MediaChunk(file: "system.wav", kind: "system", start: 0, duration: 12, recognized: true)]
        let directory = try await Exporter.export(session: session, range: TimeRange(start: 0, end: 12), source: root, destination: root.appendingPathComponent("gapped-exports"))
        let asset = AVURLAsset(url: directory.appendingPathComponent("clip.mp4"))
        let duration = try await asset.load(.duration).seconds
        guard abs(duration - 12) < 0.15 else { throw bridgeError("映像がない前後で音声が欠けた") }
        let gen = AVAssetImageGenerator(asset: asset); gen.requestedTimeToleranceBefore = .zero; gen.requestedTimeToleranceAfter = .zero
        for time in [1.0, 5, 10] {
            let image = try await gen.image(at: CMTime(seconds: time, preferredTimescale: 600)).image
            let bitmap = NSBitmapImageRep(cgImage: image)
            let color = bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 2)!.usingColorSpace(.deviceRGB)!
            guard max(color.redComponent, color.greenComponent, color.blueComponent) < 0.08 else { throw bridgeError("共有の空白期間に古い映像が残った: \(time)") }
        }
        let text = try String(contentsOf: directory.appendingPathComponent("transcript.md"), encoding: .utf8)
        let frame = NSBitmapImageRep(data: try Data(contentsOf: directory.appendingPathComponent("frames/frame-01.jpg")))!
        let color = frame.colorAt(x: frame.pixelsWide / 2, y: frame.pixelsHigh / 2)!.usingColorSpace(.deviceRGB)!
        guard max(color.redComponent, color.greenComponent, color.blueComponent) > 0.15 else { throw bridgeError("代表画像が共有の空白区間を指している") }
        guard text.contains("相手の共有"), text.contains("自分の共有"), text.contains("共有不明") else { throw bridgeError("共有状態の履歴が欠けた") }
        let data = try JSONEncoder().encode(session)
        var old = try JSONSerialization.jsonObject(with: data) as! [String: Any]; old.removeValue(forKey: "visualEvents")
        let restored = try JSONDecoder().decode(MeetingSession.self, from: JSONSerialization.data(withJSONObject: old))
        guard restored.visualEvents == nil else { throw bridgeError("旧履歴の読み込みが不正") }
        print("PASS: 相手→不明→自分の共有、空白の黒画面、12秒の連続音声、状態履歴、旧形式互換")
        print(directory.path)
    }
}
