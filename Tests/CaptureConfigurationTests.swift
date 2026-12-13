import Foundation
import ScreenCaptureKit

@main struct CaptureConfigurationTests {
    static func main() throws {
        let on = CaptureSettings.configuration(width: 1280, height: 720, microphone: true)
        let off = CaptureSettings.configuration(width: 1280, height: 720, microphone: false)
        guard on.capturesAudio, off.capturesAudio, on.excludesCurrentProcessAudio,
              on.width == 1280, on.height == 720 else { throw bridgeError("画面・PC音声設定が不正") }
        guard CaptureSettings.audioSource(.screen) == nil, CaptureSettings.audioSource(.audio) == "system" else { throw bridgeError("PC音声の分類が不正") }
        if #available(macOS 15.0, *) {
            guard on.captureMicrophone, !off.captureMicrophone, CaptureSettings.audioSource(.microphone) == "mic" else { throw bridgeError("マイク設定・分類が不正") }
        }
        guard AudioHealth.label(enabled: true, age: 6, elapsed: 20, level: 0) == "未受信",
              AudioHealth.label(enabled: true, age: 0.2, elapsed: 20, level: 0) == "静音",
              AudioHealth.label(enabled: false, age: 100, elapsed: 20, level: 0) == "オフ" else { throw bridgeError("無音と未受信を区別できない") }
        guard !CaptureFailurePolicy.endsMeeting(automatic: false, source: .video, continuesAudioOnVideoLoss: true),
              CaptureFailurePolicy.endsMeeting(automatic: false, source: .audio, continuesAudioOnVideoLoss: true),
              CaptureFailurePolicy.endsMeeting(automatic: false, source: .video) else { throw bridgeError("Teamsの映像欠落で音声まで止める、または音声エラーを無視した") }
        print("PASS: 新OSでのマイク有効・無効、PC音声との分類、未受信と静音の区別")
    }
}
