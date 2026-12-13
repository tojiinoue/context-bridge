import AppKit
import ScreenCaptureKit
import AVFoundation
import CoreMedia
import QuartzCore

struct CaptureTarget {
    let title: String
    let filter: SCContentFilter
    let width: Int
    let height: Int
    let displayID: CGDirectDisplayID?
    let windowID: CGWindowID?
    let processID: pid_t?
    var audioOnly = false
    var externalFrames = false
    var continuesAudioOnVideoLoss = false
}

enum CaptureSettings {
    static func configuration(width: Int, height: Int, microphone: Bool) -> SCStreamConfiguration {
        let config = SCStreamConfiguration()
        config.width = width; config.height = height
        config.minimumFrameInterval = CMTime(value: 1, timescale: 5)
        config.queueDepth = 5; config.pixelFormat = kCVPixelFormatType_32BGRA
        config.capturesAudio = true; config.excludesCurrentProcessAudio = true
        config.sampleRate = 48000; config.channelCount = 2; config.showsCursor = true
        if #available(macOS 15.0, *) { config.captureMicrophone = microphone }
        return config
    }
    static func audioSource(_ type: SCStreamOutputType) -> String? {
        if type == .audio { return "system" }
        if #available(macOS 15.0, *), type == .microphone { return "mic" }
        return nil
    }
}

// Media state is confined to queue; lifecycle is serialized by BridgeApp.
final class CaptureEngine: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let queue = DispatchQueue(label: "contextbridge.capture", qos: .userInitiated)
    private let finishing = DispatchGroup()
    private var stream: SCStream?
    private var visualStream: SCStream?
    private var acceptedVisualStream: SCStream?
    private var sharedSelection: SharedScreenSelection?
    private var visualGate = SharedVideoLease()
    private let renderer = SharedFrameRenderer()
    private var automatic = false
    private var externalFrames = false
    private var continuesAudioOnVideoLoss = false
    // Lifecycle methods are called on the main actor; frame state stays on queue.
    private var generation = 0
    private var lifecycleRunning = false
    private var mic: AVAudioEngine?
    private var timer: DispatchSourceTimer?
    private var directory: URL!
    private var origin: Double = 0
    private var running = false
    private var lastImage: CVPixelBuffer?
    private var width = 1280, height = 720
    private var video: VideoPart?
    private var audio: [String: AudioPart] = [:]
    private var lastLevels: [String: Double] = [:]
    private var lastDiskCheck = 0.0
    private var reportedFailure = false
    var onChunk: ((MediaChunk) -> Void)?
    var onLevel: ((String, Float) -> Void)?
    var onFailure: ((String) -> Void)?
    private var reportedVideoState: Bool?
    var onVideoState: ((Bool) -> Void)?
    var onVisualFailure: ((String) -> Void)?

    static func teamsWindowTargets() async throws -> (targets: [CaptureTarget], automaticID: CGWindowID?) {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        let candidates = TeamsWindowSelector.candidates(content.windows.compactMap { window in
            guard let owner = window.owningApplication else { return nil }
            return TeamsWindowCandidate(id: window.windowID, processID: owner.processID, bundleID: owner.bundleIdentifier, title: window.title ?? "Teams", frame: window.frame, layer: window.windowLayer)
        })
        let targets = candidates.compactMap { candidate -> CaptureTarget? in
            guard let window = content.windows.first(where: { $0.windowID == candidate.id && $0.owningApplication?.processID == candidate.processID }) else { return nil }
            let width = min(1440, Int(window.frame.width) * 2) / 2 * 2
            let height = max(2, Int(Double(width) * window.frame.height / window.frame.width) / 2 * 2)
            return CaptureTarget(title: "Teamsウィンドウ全体: \(candidate.title)", filter: SCContentFilter(desktopIndependentWindow: window), width: width, height: height, displayID: nil, windowID: candidate.id, processID: candidate.processID, continuesAudioOnVideoLoss: true)
        }
        guard !targets.isEmpty else { throw bridgeError("Teamsのウィンドウが見つかりません。会議の窓を表示して手動記録を選んでください。") }
        return (targets, TeamsWindowSelector.automaticChoice(candidates)?.id)
    }
    static func chromeAudioTarget() async throws -> CaptureTarget {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        let apps = content.applications.filter { $0.bundleIdentifier == "com.google.Chrome" }
        guard !apps.isEmpty, let display = content.displays.first else { throw bridgeError("Google Chromeが見つかりません") }
        return CaptureTarget(title: "Google Meet · Chrome全体の音声", filter: SCContentFilter(display: display, including: apps, exceptingWindows: []), width: 1440, height: 900, displayID: nil, windowID: nil, processID: apps.first?.processID, audioOnly: true, externalFrames: true)
    }

    static func targets() async throws -> [CaptureTarget] {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        let own = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        var targets = content.displays.enumerated().map { index, display in
            let width = min(1440, display.width)
            let height = max(2, Int(Double(width) * Double(display.height) / Double(display.width)) / 2 * 2)
            return CaptureTarget(title: "画面\(index + 1) 全体（PC音声全体）", filter: SCContentFilter(display: display, excludingApplications: own, exceptingWindows: []), width: width / 2 * 2, height: height, displayID: display.displayID, windowID: nil, processID: nil)
        }
        targets += content.windows.filter { $0.owningApplication?.processID != ProcessInfo.processInfo.processIdentifier && $0.frame.width >= 200 && $0.frame.height >= 100 && !($0.title ?? "").isEmpty }.sorted { ($0.owningApplication?.applicationName ?? "") < ($1.owningApplication?.applicationName ?? "") }.map { window in
            let width = min(1440, max(320, Int(window.frame.width) * 2)) / 2 * 2
            let height = max(2, Int(Double(width) * window.frame.height / window.frame.width) / 2 * 2)
            return CaptureTarget(title: "\(window.owningApplication?.applicationName ?? "アプリ"): \(window.title ?? "ウィンドウ")（音声はアプリ全体）", filter: SCContentFilter(desktopIndependentWindow: window), width: width, height: height, displayID: nil, windowID: window.windowID, processID: window.owningApplication?.processID)
        }
        return targets
    }

    @MainActor func start(target: CaptureTarget, directory: URL, useMicrophone: Bool, timelineOrigin: Double) async throws {
        generation += 1; lifecycleRunning = true; automatic = target.audioOnly
        externalFrames = target.externalFrames; continuesAudioOnVideoLoss = target.continuesAudioOnVideoLoss
        self.directory = directory; width = target.width; height = target.height
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("media"), withIntermediateDirectories: true)
        let configuration = CaptureSettings.configuration(width: width, height: height, microphone: useMicrophone)
        let capture = SCStream(filter: target.filter, configuration: configuration, delegate: self)
        if !target.audioOnly { try capture.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue) }
        try capture.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
        var nativeMicrophone = false
        if #available(macOS 15.0, *), useMicrophone {
            try capture.addStreamOutput(self, type: .microphone, sampleHandlerQueue: queue)
            nativeMicrophone = true
        }
        origin = timelineOrigin
        running = true; stream = capture; reportedVideoState = nil
        do {
            try await capture.startCapture()
            if useMicrophone && !nativeMicrophone {
                let engine = AVAudioEngine()
                let node = engine.inputNode
                let format = node.outputFormat(forBus: 0)
                guard format.sampleRate > 0, format.channelCount > 0 else { throw bridgeError("マイクを利用できません。入力機器を確認してください。") }
                node.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, when in
                    guard let self, let copy = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: buffer.frameLength) else { return }
                    copy.frameLength = buffer.frameLength
                    let src = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: buffer.audioBufferList))
                    let dst = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
                    for i in 0..<min(src.count, dst.count) { if let a = src[i].mData, let b = dst[i].mData { memcpy(b, a, Int(src[i].mDataByteSize)) } }
                    let stamp = when.isHostTimeValid ? AVAudioTime.seconds(forHostTime: when.hostTime) : CMClockGetTime(CMClockGetHostTimeClock()).seconds
                    self.queue.async { self.acceptAudio(copy, source: "mic", at: max(0, stamp - self.origin)) }
                }
                mic = engine; engine.prepare(); try engine.start()
            }
            queue.async {
                let timer = DispatchSource.makeTimerSource(queue: self.queue)
                timer.schedule(deadline: .now(), repeating: .milliseconds(200))
                timer.setEventHandler { [weak self] in self?.writeVideoTick() }
                self.timer = timer; timer.resume()
            }
        } catch { await stop(); throw error }
    }

    @MainActor func updateSharedScreen(_ selection: SharedScreenSelection?, observedAt: Double) async {
        guard lifecycleRunning, automatic, !externalFrames else { return }
        let currentGeneration = generation
        let unchanged = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            queue.async {
                let same = self.sharedSelection == selection && self.acceptedVisualStream != nil
                if same { self.visualGate.observe(at: observedAt) }
                else {
                    self.lastImage = nil; self.visualGate.clear(); self.acceptedVisualStream = nil; self.sharedSelection = nil
                    self.closeVideo(at: ProcessInfo.processInfo.systemUptime - self.origin)
                }
                c.resume(returning: same)
            }
        }
        guard !unchanged else { return }
        let old = visualStream; visualStream = nil
        try? await old?.stopCapture()
        guard let selection, lifecycleRunning, generation == currentGeneration, !Task.isCancelled else { return }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            guard lifecycleRunning, generation == currentGeneration, !Task.isCancelled else { return }
            guard let window = content.windows.first(where: { $0.windowID == selection.windowID && $0.owningApplication?.processID == selection.processID }) else { throw bridgeError("共有元のウィンドウが見つかりません") }
            guard selection.matches(window: ShareWindow(id: window.windowID, processID: window.owningApplication!.processID, title: window.title ?? "", frame: window.frame)) else { throw bridgeError("共有ウィンドウの位置・サイズを再確認中") }
            let config = CaptureSettings.configuration(width: max(2, Int(window.frame.width) / 2 * 2), height: max(2, Int(window.frame.height) / 2 * 2), microphone: false)
            config.capturesAudio = false; config.showsCursor = false; config.ignoreShadowsSingleWindow = true
            let candidate = SCStream(filter: SCContentFilter(desktopIndependentWindow: window), configuration: config, delegate: self)
            try candidate.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
            visualStream = candidate
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                queue.async { self.sharedSelection = selection; self.acceptedVisualStream = candidate; self.visualGate.observe(at: observedAt); c.resume() }
            }
            try await candidate.startCapture()
            if !lifecycleRunning || generation != currentGeneration || Task.isCancelled {
                try? await candidate.stopCapture()
            }
        } catch {
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                queue.async { self.pauseVisual("共有映像を取得できません · 音声は記録中"); c.resume() }
            }
        }
    }

    @MainActor func updateMeetFrame(_ data: Data?, observedAt: Double) {
        guard lifecycleRunning, externalFrames else { return }
        queue.async {
            guard self.running else { return }
            guard let data else { self.pauseVisual("Meetの共有映像を確認できません · 音声は記録中"); return }
            do {
                self.lastImage = try self.renderer.renderJPEG(data, width: self.width, height: self.height)
                self.visualGate.observe(at: observedAt); self.visualGate.receiveFrame(at: observedAt)
            } catch { self.pauseVisual("Meet共有映像を読み取れません · 音声は記録中") }
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard running, sampleBuffer.isValid else { return }
        if type == .screen {
            if automatic && (stream !== acceptedVisualStream || !visualGate.observationIsFresh(at: ProcessInfo.processInfo.systemUptime)) { return }
            if let list = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
               let raw = list.first?[.status] as? Int, let status = SCFrameStatus(rawValue: raw) {
                if automatic && (status == .complete || status == .idle) { visualGate.receiveFrame(at: ProcessInfo.processInfo.systemUptime) }
                if status == .complete {
                    if automatic, let rect = sharedSelection?.normalizedRect, let buffer = sampleBuffer.imageBuffer {
                        do { lastImage = try renderer.render(buffer, normalizedRect: rect, width: width, height: height) }
                        catch { pauseVisual("共有領域の切り抜きに失敗 · 音声は記録中") }
                    } else { lastImage = sampleBuffer.imageBuffer }
                }
                else if status == .blank || status == .suspended || status == .stopped {
                    lastImage = nil
                    if automatic || continuesAudioOnVideoLoss { pauseVisual("映像が一時停止 · 音声は記録中") }
                    else { fail("録画対象の映像を取得できなくなりました。記録を停止します。対象を確認して再開してください。") }
                }
            }
        } else if let source = CaptureSettings.audioSource(type) {
            guard stream === self.stream else { return }
            do {
                try sampleBuffer.withAudioBufferList { list, _ in
                    guard let description = sampleBuffer.formatDescription,
                          let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(description),
                          let format = AVAudioFormat(streamDescription: asbd),
                          let pcm = AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: list.unsafePointer, deallocator: nil) else { return }
                    acceptAudio(pcm, source: source, at: max(0, sampleBuffer.presentationTimeStamp.seconds - origin))
                }
            } catch { fail("\(source == "mic" ? "マイク" : "PC音声")の読み取りに失敗しました: \(error.localizedDescription)") }
        }
    }
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        queue.async {
            guard self.running else { return }
            if stream === self.acceptedVisualStream { self.pauseVisual("共有映像が停止 · 音声は記録中") }
            else if stream === self.stream { self.fail("音声・画面収録が停止しました: \(error.localizedDescription)") }
        }
    }
    private func pauseVisual(_ message: String) {
        lastImage = nil; visualGate.clear(); acceptedVisualStream = nil; sharedSelection = nil
        closeVideo(at: ProcessInfo.processInfo.systemUptime - origin)
        DispatchQueue.main.async { self.onVisualFailure?(message) }
    }

    private func acceptAudio(_ pcm: AVAudioPCMBuffer, source: String, at time: Double) {
        guard running, pcm.frameLength > 0, time.isFinite else { return }
        do {
            if let part = audio[source], (time - part.start >= 8 || abs(time - part.end) > 0.12 || part.format != pcm.format) { closeAudio(source) }
            if audio[source] == nil { audio[source] = try AudioPart(directory: directory, kind: source, start: time, format: pcm.format) }
            guard let part = audio[source] else { return }
            try part.file.write(from: pcm)
            part.frames += Int64(pcm.frameLength)
            let level = AudioLevels.rms(pcm)
            part.peakLevel = max(part.peakLevel, level)
            if time - (lastLevels[source] ?? -1) > 0.25 {
                lastLevels[source] = time
                DispatchQueue.main.async { self.onLevel?(source, level) }
            }
        } catch { fail("音声を保存できません: \(error.localizedDescription)") }
    }
    private func closeAudio(_ source: String) {
        guard let part = audio.removeValue(forKey: source) else { return }
        let chunk = MediaChunk(file: part.relativePath, kind: source, start: part.start, duration: Double(part.frames) / part.format.sampleRate, recognized: part.peakLevel < 0.0000001)
        // Release the file before publishing it to the transcription worker.
        part.close()
        if chunk.duration > 0 { publish(chunk) }
    }
    private func reportVideoState(_ recording: Bool) {
        guard reportedVideoState != recording else { return }
        reportedVideoState = recording
        DispatchQueue.main.async { self.onVideoState?(recording) }
    }
    private func writeVideoTick() {
        guard running else { return }
        let time = CMClockGetTime(CMClockGetHostTimeClock()).seconds - origin
        if time - lastDiskCheck >= 5 {
            lastDiskCheck = time
            if let attrs = try? FileManager.default.attributesOfFileSystem(forPath: directory.path), let bytes = attrs[.systemFreeSize] as? NSNumber, bytes.int64Value < 1_000_000_000 {
                fail("空き容量が1GB未満になりました。記録を停止します。"); return
            }
        }
        if automatic && !visualGate.isFresh(at: ProcessInfo.processInfo.systemUptime) {
            if lastImage != nil { pauseVisual("共有の確認が途切れました · 音声は記録中") }
            reportVideoState(false)
            return
        }
        guard let image = lastImage else { closeVideo(at: time); reportVideoState(false); return }
        do {
            if let part = video, time - part.start >= 5 { closeVideo(at: time) }
            if video == nil { video = try VideoPart(directory: directory, start: time, width: width, height: height) }
            guard let part = video else { return }
            if part.input.isReadyForMoreMediaData {
                guard part.adaptor.append(image, withPresentationTime: CMTime(seconds: time - part.start, preferredTimescale: 600)) else { throw part.writer.error ?? bridgeError("映像フレームを保存できません") }
                reportVideoState(true)
            } else if part.writer.status == .failed { throw part.writer.error ?? bridgeError("映像の保存が停止しました") }
        } catch {
            reportVideoState(false)
            if automatic || continuesAudioOnVideoLoss { pauseVisual("映像を保存できません · 音声は記録中") }
            else { fail("映像を保存できません: \(error.localizedDescription)") }
        }
    }
    private func closeVideo(at end: Double) {
        guard let part = video else { return }; video = nil
        part.writer.endSession(atSourceTime: CMTime(seconds: max(0.01, end - part.start), preferredTimescale: 600))
        part.input.markAsFinished(); finishing.enter()
        part.writer.finishWriting {
            if part.writer.status == .completed {
                self.publish(MediaChunk(file: part.relativePath, kind: "video", start: part.start, duration: max(0, end - part.start)))
            } else { self.queue.async {
                if CaptureFailurePolicy.endsMeeting(automatic: self.automatic, source: .video, continuesAudioOnVideoLoss: self.continuesAudioOnVideoLoss) { self.fail(part.writer.error?.localizedDescription ?? "録画ファイルを確定できません") }
                else { self.pauseVisual("共有映像の保存に失敗 · 音声は記録中") }
            } }
            self.finishing.leave()
        }
    }
    private func publish(_ chunk: MediaChunk) { DispatchQueue.main.async { self.onChunk?(chunk) } }
    private func fail(_ text: String) {
        guard !reportedFailure else { return }; reportedFailure = true
        DispatchQueue.main.async { self.onFailure?(text) }
    }
    func flush() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async {
                self.closeVideo(at: CMClockGetTime(CMClockGetHostTimeClock()).seconds - self.origin)
                for key in Array(self.audio.keys) { self.closeAudio(key) }
                self.finishing.notify(queue: .main) { continuation.resume() }
            }
        }
    }
    @MainActor func stop() async {
        generation += 1; lifecycleRunning = false
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            queue.async { self.acceptedVisualStream = nil; self.visualGate.clear(); self.lastImage = nil; c.resume() }
        }
        let old = visualStream; visualStream = nil; try? await old?.stopCapture()
        mic?.inputNode.removeTap(onBus: 0); mic?.stop(); mic = nil
        try? await stream?.stopCapture(); stream = nil
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async { self.running = false; self.timer?.cancel(); self.timer = nil; continuation.resume() }
        }
        await flush()
    }
}

enum AudioLevels {
    static func rms(_ pcm: AVAudioPCMBuffer) -> Float {
        guard let data = pcm.floatChannelData else { return 1 }
        let frames = Int(pcm.frameLength), channels = Int(pcm.format.channelCount)
        guard frames > 0, channels > 0 else { return 0 }
        var sum: Float = 0
        for channel in 0..<channels {
            for frame in 0..<frames {
                let value = pcm.format.isInterleaved ? data[0][frame * channels + channel] : data[channel][frame]
                sum += value * value
            }
        }
        return sqrt(sum / Float(frames * channels))
    }
}
final class AudioPart {
    var file: AVAudioFile!
    let format: AVAudioFormat
    let start: Double
    let relativePath: String
    var frames: Int64 = 0
    var peakLevel: Float = 0
    var end: Double { start + Double(frames) / format.sampleRate }
    init(directory: URL, kind: String, start: Double, format: AVAudioFormat) throws {
        self.start = start; self.format = format
        relativePath = "media/\(kind)-\(UUID().uuidString).caf"
        file = try AVAudioFile(forWriting: directory.appendingPathComponent(relativePath), settings: format.settings, commonFormat: format.commonFormat, interleaved: format.isInterleaved)
    }
    func close() { file = nil }
}
final class VideoPart {
    let start: Double
    let relativePath: String
    let writer: AVAssetWriter
    let input: AVAssetWriterInput
    let adaptor: AVAssetWriterInputPixelBufferAdaptor
    init(directory: URL, start: Double, width: Int, height: Int) throws {
        self.start = start
        relativePath = "media/video-\(UUID().uuidString).mp4"
        writer = try AVAssetWriter(outputURL: directory.appendingPathComponent(relativePath), fileType: .mp4)
        input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height, AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 1_500_000, AVVideoMaxKeyFrameIntervalKey: 10]])
        input.expectsMediaDataInRealTime = true
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height])
        guard writer.canAdd(input) else { throw bridgeError("映像エンコーダーを利用できません") }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? bridgeError("映像保存を開始できません") }
        writer.startSession(atSourceTime: .zero)
    }
}
