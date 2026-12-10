import Foundation
import AVFoundation

@main struct CaptureWriterTests {
    static func main() async throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        try FileManager.default.createDirectory(at: root.appendingPathComponent("media"), withIntermediateDirectories: true)
        let part = try VideoPart(directory: root, start: 10, width: 320, height: 240)
        for n in 0..<10 {
            var raw: CVPixelBuffer?
            CVPixelBufferCreate(kCFAllocatorDefault, 320, 240, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &raw)
            guard let image = raw else { throw bridgeError("画像バッファなし") }
            CVPixelBufferLockBaseAddress(image, [])
            memset(CVPixelBufferGetBaseAddress(image), Int32(n * 20), CVPixelBufferGetDataSize(image))
            CVPixelBufferUnlockBaseAddress(image, [])
            while !part.input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 10_000_000) }
            guard part.adaptor.append(image, withPresentationTime: CMTime(value: Int64(n), timescale: 5)) else { throw part.writer.error ?? bridgeError("映像書込失敗") }
        }
        part.writer.endSession(atSourceTime: CMTime(value: 2, timescale: 1)); part.input.markAsFinished()
        await part.writer.finishWriting()
        guard part.writer.status == .completed else { throw part.writer.error ?? bridgeError("映像確定失敗") }
        let asset = AVURLAsset(url: root.appendingPathComponent(part.relativePath))
        let length = try await asset.load(.duration).seconds
        guard abs(length - 2) < 0.05 else { throw bridgeError("映像の長さが不正: \(length)") }
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
        let audio = try AudioPart(directory: root, kind: "system", start: 10, format: format)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48000)!
        buffer.frameLength = 48000
        for i in 0..<48000 { buffer.floatChannelData![0][i] = 0; buffer.floatChannelData![1][i] = 0.1 }
        guard AudioLevels.rms(buffer) > 0.05 else { throw bridgeError("右チャンネルだけの発言が無音扱いされています") }
        for channel in 0..<2 { for i in 0..<48000 { buffer.floatChannelData![channel][i] = 0.1 * sin(Float(i) / 20) } }
        try audio.file.write(from: buffer); audio.close()
        let read = try AVAudioFile(forReading: root.appendingPathComponent(audio.relativePath))
        guard read.length == 48000 else { throw bridgeError("音声が欠落しています") }
        print("PASS: 実収録に使う映像writerの2秒確定と、2ch音声CAFの48000フレームを検証")
    }
}
