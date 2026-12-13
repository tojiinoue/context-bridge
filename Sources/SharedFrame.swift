import Foundation
import CoreImage
import CoreVideo
import ImageIO

struct SharedFrameGate {
    private var observed: Double?
    mutating func renew(at time: Double) { observed = time }
    mutating func clear() { observed = nil }
    func isFresh(at time: Double) -> Bool { observed.map { time >= $0 && time - $0 <= 2 } ?? false }
}

struct SharedVideoLease {
    private var observation = SharedFrameGate()
    private var frames = SharedFrameGate()
    mutating func observe(at time: Double) { observation.renew(at: time) }
    mutating func receiveFrame(at time: Double) { frames.renew(at: time) }
    mutating func clear() { observation.clear(); frames.clear() }
    func isFresh(at time: Double) -> Bool { observation.isFresh(at: time) && frames.isFresh(at: time) }
    func observationIsFresh(at time: Double) -> Bool { observation.isFresh(at: time) }
}
enum CaptureFailurePolicy {
    enum Source { case video, audio }
    static func endsMeeting(automatic: Bool, source: Source, continuesAudioOnVideoLoss: Bool = false) -> Bool { !(automatic || continuesAudioOnVideoLoss) || source == .audio }
}

final class SharedFrameRenderer {
    private let context = CIContext()
    func renderJPEG(_ data: Data, width: Int, height: Int) throws -> CVPixelBuffer {
        guard data.count <= 525_000, data.starts(with: [0xff, 0xd8]),
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int,
              w > 0, h > 0, w <= 1920, h <= 1080, let image = CIImage(data: data) else { throw bridgeError("Meet共有画像の形式・サイズが不正です") }
        var buffer: CVPixelBuffer?
        guard CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer) == kCVReturnSuccess, let buffer else { throw bridgeError("Meet共有画像を展開できません") }
        context.render(image, to: buffer)
        return try render(buffer, normalizedRect: CGRect(x: 0, y: 0, width: 1, height: 1), width: width, height: height)
    }
    func render(_ buffer: CVPixelBuffer, normalizedRect rect: CGRect, width: Int, height: Int) throws -> CVPixelBuffer {
        guard SharedScreenResolver.valid(rect), CGRect(x: 0, y: 0, width: 1, height: 1).contains(rect) else { throw bridgeError("共有領域がウィンドウの範囲外です") }
        let image = CIImage(cvPixelBuffer: buffer), size = image.extent.size
        let crop = CGRect(x: rect.minX * size.width, y: (1 - rect.maxY) * size.height, width: rect.width * size.width, height: rect.height * size.height)
        let scale = min(Double(width) / crop.width, Double(height) / crop.height)
        let cropped = image.cropped(to: crop).transformed(by: CGAffineTransform(translationX: -crop.minX, y: -crop.minY))
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            .transformed(by: CGAffineTransform(translationX: (Double(width) - crop.width * scale) / 2, y: (Double(height) - crop.height * scale) / 2))
        let canvas = CGRect(x: 0, y: 0, width: width, height: height)
        let output = cropped.composited(over: CIImage(color: .black).cropped(to: canvas))
        var result: CVPixelBuffer?
        guard CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &result) == kCVReturnSuccess, let result else { throw bridgeError("共有映像のバッファを作成できません") }
        context.render(output, to: result)
        return result
    }
}
