// Runs the app's real curve, frame processor and recorder on a Mac (no camera needed), then
// decodes the recording and checks it against the LogDash curve. Built by the GitHub workflow.
import AVFoundation
import CoreImage

let width = 1920, height = 1080, bars = 32, frames = 30
let patch: [Float] = [0.8, 0.3, 0.2] // colour strip along the bottom quarter

func yuv(_ c: [Float]) -> (Float, Float, Float) { // Rec.709
    let y = 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]
    return (y, (c[2] - y) / 1.8556, (c[0] - y) / 1.5748)
}

/// A fake camera frame: 32 grey bars on top, one colour strip underneath, 8-bit full range like the iPhone's.
func cameraFrame() -> CVPixelBuffer {
    var out: CVPixelBuffer?
    let attrs = [kCVPixelBufferIOSurfacePropertiesKey: [:], kCVPixelBufferMetalCompatibilityKey: true] as CFDictionary
    CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, attrs, &out)
    let b = out!
    CVBufferSetAttachment(b, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
    CVPixelBufferLockBaseAddress(b, [])
    let p = yuv(patch), split = height * 3 / 4
    let y = CVPixelBufferGetBaseAddressOfPlane(b, 0)!.assumingMemoryBound(to: UInt8.self)
    let yRow = CVPixelBufferGetBytesPerRowOfPlane(b, 0)
    for r in 0..<height { for x in 0..<width {
        y[r * yRow + x] = r < split ? UInt8(x * bars / width * 255 / (bars - 1)) : UInt8((p.0 * 255).rounded())
    } }
    let c = CVPixelBufferGetBaseAddressOfPlane(b, 1)!.assumingMemoryBound(to: UInt8.self)
    let cRow = CVPixelBufferGetBytesPerRowOfPlane(b, 1)
    for r in 0..<height / 2 { for x in 0..<width / 2 {
        c[r * cRow + 2 * x] = r < split / 2 ? 128 : UInt8((128 + p.1 * 255).rounded())
        c[r * cRow + 2 * x + 1] = r < split / 2 ? 128 : UInt8((128 + p.2 * 255).rounded())
    } }
    CVPixelBufferUnlockBaseAddress(b, [])
    return b
}

var failures = 0
func check(_ ok: Bool, _ what: String) {
    print(ok ? "PASS  \(what)" : "FAIL  \(what)")
    if !ok { failures += 1 }
}

let processor = FrameProcessor()
let camera = cameraFrame()
let frame = processor.process(camera, look: .rec709, zebras: true, zebraLevel: 0.95)

// bars 30 and 31 of 32 are above 95 %, over three quarters of the height
let clip = processor.clipFraction(of: frame.clipMask), wantClip = Float(2) / Float(bars) * 0.75
check(abs(clip - wantClip) < 0.01, "clip meter reads \(clip), expected \(wantClip)")

let folder = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
try processor.context.writePNGRepresentation(of: frame.preview, to: folder.appendingPathComponent("preview.png"),
                                             format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
print("hardware 10-bit HEVC on this machine: \(Recorder.supportsHEVC10)")

for codec in Recorder.Codec.allCases {
    let url = folder.appendingPathComponent("\(codec).mov")
    try? FileManager.default.removeItem(at: url)
    do {
        let rec = try Recorder(url: url, width: width, height: height, fps: 25, codec: codec, bitrateMbps: 50, audioFormat: nil)
        for i in 0..<frames {
            let f = processor.process(camera, look: .flat, zebras: true, zebraLevel: 0.95)
            rec.appendVideo(f.log, at: CMTime(value: CMTimeValue(i), timescale: 25), context: processor.context)
            Thread.sleep(forTimeInterval: 0.1)
        }
        let done = DispatchSemaphore(value: 0)
        var saved = false
        rec.finish { u, e in saved = u != nil; if let e { print(e) }; done.signal() }
        done.wait()
        check(saved && rec.droppedFrames == 0, "\(codec.rawValue): file saved, \(rec.droppedFrames) dropped")
        guard saved else { continue }

        let asset = AVURLAsset(url: url), reader = try AVAssetReader(asset: asset)
        let track = try await asset.loadTracks(withMediaType: .video)[0]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange])
        reader.add(output)
        reader.startReading()
        let b = CMSampleBufferGetImageBuffer(output.copyNextSampleBuffer()!)!
        CVPixelBufferLockBaseAddress(b, .readOnly)
        func read(_ plane: Int, _ row: Int, _ index: Int) -> Float { // 10-bit code value
            let base = CVPixelBufferGetBaseAddressOfPlane(b, plane)! + row * CVPixelBufferGetBytesPerRowOfPlane(b, plane)
            return Float(base.assumingMemoryBound(to: UInt16.self)[index] >> 6)
        }
        var worst: Float = 0
        for i in 0..<bars {
            let v = Float(i * 255 / (bars - 1)) / 255
            let got = (read(0, 300, i * width / bars + width / bars / 2) - 64) / 876
            worst = max(worst, abs(got - LogCurve.encode(v)))
        }
        check(worst < 0.01, "\(codec.rawValue): grey bars match the curve, worst error \(worst)")
        let want = yuv(patch.map(LogCurve.encode)), row = height * 7 / 8
        let dy = abs((read(0, row, width / 2) - 64) / 876 - want.0)
        let db = abs((read(1, row / 2, width / 2) - 512) / 896 - want.1)
        let dr = abs((read(1, row / 2, width / 2 + 1) - 512) / 896 - want.2)
        check(max(dy, db, dr) < 0.01, "\(codec.rawValue): colour strip matches and is the right way up, errors \(dy) \(db) \(dr)")
    } catch {
        check(codec == .hevc10 && !Recorder.supportsHEVC10, "\(codec.rawValue): refused cleanly (\(error.localizedDescription))")
    }
}
exit(failures == 0 ? 0 : 1)
