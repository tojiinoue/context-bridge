import Foundation
import CoreImage
import CoreVideo
import AppKit

@main struct SharedFrameTests {
    static func main() throws {
        let context = CIContext(options: [.useSoftwareRenderer: true])
        var input: CVPixelBuffer?
        CVPixelBufferCreate(nil, 200, 100, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &input)
        let background = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: CGRect(x: 0, y: 0, width: 200, height: 100))
        let blueTopRight = CIImage(color: CIColor(red: 0, green: 0, blue: 1)).cropped(to: CGRect(x: 100, y: 50, width: 100, height: 50))
        context.render(blueTopRight.composited(over: background), to: input!)
        let renderer = SharedFrameRenderer()
        let cg = context.createCGImage(background, from: background.extent)!
        let jpeg = NSBitmapImageRep(cgImage: cg).representation(using: .jpeg, properties: [:])!
        let decoded = try renderer.renderJPEG(jpeg, width: 1440, height: 900)
        guard CVPixelBufferGetWidth(decoded) == 1440, CVPixelBufferGetHeight(decoded) == 900 else { throw bridgeError("Meet JPEGのサイズが不正") }
        do { _ = try renderer.renderJPEG(Data("invalid".utf8), width: 1440, height: 900); throw bridgeError("不正JPEGを許可") }
        catch let error as NSError where error.localizedDescription == "不正JPEGを許可" { throw error } catch { }
        let result = try renderer.render(input!, normalizedRect: CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5), width: 100, height: 100)
        CVPixelBufferLockBaseAddress(result, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(result, .readOnly) }
        let p = CVPixelBufferGetBaseAddress(result)!.assumingMemoryBound(to: UInt8.self)
        let stride = CVPixelBufferGetBytesPerRow(result)
        for y in 0..<100 { for x in 0..<100 {
            let i = y * stride + x * 4
            guard p[i + 2] < 5 else { throw bridgeError("共有領域外の赤色が漏れた") }
        } }
        guard p[50 * stride + 50 * 4] > 240, p[5 * stride + 50 * 4] < 5 else { throw bridgeError("切抜き・余白が不正") }
        do { _ = try renderer.render(input!, normalizedRect: CGRect(x: -0.1, y: 0, width: 1, height: 1), width: 100, height: 100); throw bridgeError("範囲外が通った") }
        catch let error as NSError where error.localizedDescription == "範囲外が通った" { throw error }
        catch { }
        var gate = SharedFrameGate()
        gate.renew(at: 10)
        guard gate.isFresh(at: 11), !gate.isFresh(at: 13) else { throw bridgeError("観察の時間切れが効かない") }
        gate.clear()
        guard !gate.isFresh(at: 11) else { throw bridgeError("共有終了後も映像を許可している") }
        var lease = SharedVideoLease()
        lease.observe(at: 10); lease.receiveFrame(at: 10)
        guard lease.isFresh(at: 11) else { throw bridgeError("有効な共有が失効した") }
        lease.observe(at: 14)
        guard !lease.isFresh(at: 14) else { throw bridgeError("AXが継続しても映像の途絶を検知する必要がある") }
        guard CaptureFailurePolicy.endsMeeting(automatic: true, source: .audio), !CaptureFailurePolicy.endsMeeting(automatic: true, source: .video), CaptureFailurePolicy.endsMeeting(automatic: false, source: .video) else { throw bridgeError("映像障害で音声まで停止する") }
        print("PASS: 上端基準の切抜き、領域外の除外、黒余白、共有証拠の失効")
    }
}
