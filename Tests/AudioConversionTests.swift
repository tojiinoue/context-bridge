import Foundation
import AVFoundation

@main struct AudioConversionTests {
    static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for rate in [44100.0, 48000.0] {
            let input = root.appendingPathComponent("input.caf"), output = root.appendingPathComponent("output.wav")
            let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)!
            var file: AVAudioFile? = try AVAudioFile(forWriting: input, settings: format.settings)
            let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(rate))!
            pcm.frameLength = pcm.frameCapacity
            for i in 0..<Int(pcm.frameLength) { pcm.floatChannelData![0][i] = 0; pcm.floatChannelData![1][i] = 0.2 * sin(Float(i) * 0.06) }
            try file!.write(from: pcm); file = nil
            try AudioConversion.makeWhisperWAV(from: input, to: output)
            let converted = try AVAudioFile(forReading: output)
            guard converted.fileFormat.sampleRate == 16000, converted.fileFormat.channelCount == 1,
                  abs(converted.length - 16000) <= 2 else { throw bridgeError("変換後のサンプル数・形式が不正") }
            let samples = AVAudioPCMBuffer(pcmFormat: converted.processingFormat, frameCapacity: AVAudioFrameCount(converted.length))!
            try converted.read(into: samples)
            guard (0..<Int(samples.frameLength)).contains(where: { abs(samples.floatChannelData![0][$0]) > 0.01 }) else { throw bridgeError("右チャンネルの音声が欠落") }
            print("PASS: \(Int(rate))Hz stereo → 16000Hz mono、1秒・右側音声を保持")
        }
        do {
            try AudioConversion.makeWhisperWAV(from: root.appendingPathComponent("missing.caf"), to: root.appendingPathComponent("missing.wav"))
            throw bridgeError("存在しない入力を受理")
        } catch let e as NSError where e.domain != "ContextBridge" { print("PASS: 不明な入力をエラーにする") }
    }
}
