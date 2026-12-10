import Foundation

@main struct PortableSmoke {
    static func main() throws {
        let app = URL(fileURLWithPath: CommandLine.arguments[1])
        let input = URL(fileURLWithPath: CommandLine.arguments[2])
        let worker = Transcriber(executable: app.appendingPathComponent("Contents/Resources/whisper-cli"), model: app.appendingPathComponent("Contents/Resources/ggml-small.bin"))
        guard worker.isReady else { throw bridgeError("展開したアプリに依存が不足") }
        let chunk = MediaChunk(file: input.lastPathComponent, kind: "mic", start: 5, duration: 30)
        let words = try worker.recognize(chunk, directory: input.deletingLastPathComponent())
        guard words.contains(where: { $0.text.contains("会議") }), words.allSatisfy({ $0.start >= 5 }) else { throw bridgeError("日本語の認識または時刻変換に失敗") }
        print("PASS: 展開した配布アプリのモデルとエンジン＋Mac標準変換で日本語を認識。ffmpeg未使用。")
    }
}
