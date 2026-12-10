import Foundation
import AVFoundation

enum AudioConversion {
    static func makeWhisperWAV(from source: URL, to destination: URL) throws {
        let input = try AVAudioFile(forReading: source)
        guard input.length > 0,
              let outputFormat = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1),
              let converter = AVAudioConverter(from: input.processingFormat, to: outputFormat),
              let inputBuffer = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: 4096),
              let outputBuffer = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: 4096) else {
            throw bridgeError("音声変換に必要な形式を準備できません")
        }
        converter.downmix = true
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000,
            AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false]
        let output = try AVAudioFile(forWriting: destination, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        var readError: Error?
        while true {
            var conversionError: NSError?
            outputBuffer.frameLength = 0
            let status = converter.convert(to: outputBuffer, error: &conversionError) { requested, state in
                guard input.framePosition < input.length else { state.pointee = .endOfStream; return nil }
                do {
                    try input.read(into: inputBuffer, frameCount: min(requested, inputBuffer.frameCapacity))
                    state.pointee = inputBuffer.frameLength > 0 ? .haveData : .endOfStream
                    return inputBuffer.frameLength > 0 ? inputBuffer : nil
                } catch { readError = error; state.pointee = .endOfStream; return nil }
            }
            if let readError { throw readError }
            if let conversionError { throw conversionError }
            if outputBuffer.frameLength > 0 { try output.write(from: outputBuffer) }
            if status == .endOfStream { break }
            if status == .error { throw bridgeError("音声変換に失敗しました") }
            if status == .inputRanDry && outputBuffer.frameLength == 0 { throw bridgeError("音声変換が途中で停止しました") }
        }
    }
}
