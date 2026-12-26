import CoreImage
import CoreImage.CIFilterBuiltins
import Metal

enum PreviewLook: String, CaseIterable, Identifiable {
    case rec709 = "709 LUT"
    case flat = "Flat"
    var id: String { rawValue }
}

struct ProcessedFrame {
    let log: CIImage       // goes to the recorder
    let preview: CIImage   // goes to the screen
    let clipMask: CIImage  // 1 where any channel of the normal image is above the zebra level
}

/// All per-frame image maths. Colour management is switched OFF on purpose, so the cubes act on the
/// raw Rec.709 code values exactly like the .cube file does in Resolve / ffmpeg.
final class FrameProcessor {
    let device: MTLDevice
    let context: CIContext

    private let toLog = CIFilter.colorCube()
    private let toRec709 = CIFilter.colorCube()
    private let maxComponent = CIFilter.maximumComponent()
    private let threshold = CIFilter.colorThreshold()
    private let blend = CIFilter.blendWithMask()
    private let average = CIFilter.areaAverage()
    private let stripes: CIImage

    init() {
        device = MTLCreateSystemDefaultDevice()!
        context = CIContext(mtlDevice: device, options: [
            .workingColorSpace: NSNull(),
            .outputColorSpace: NSNull(),
            .workingFormat: NSNumber(value: CIFormat.RGBAh.rawValue), // half float, so 10-bit output keeps precision
            .cacheIntermediates: false,
        ])
        let n = 64
        toLog.cubeDimension = Float(n)
        toLog.cubeData = LogCurve.cubeData(size: n, LogCurve.encode)
        toRec709.cubeDimension = Float(n)
        toRec709.cubeData = LogCurve.cubeData(size: n, LogCurve.decode)

        let s = CIFilter.stripesGenerator()
        s.color0 = CIColor(red: 1, green: 1, blue: 1)
        s.color1 = CIColor(red: 0, green: 0, blue: 0)
        s.width = 8
        s.sharpness = 1
        stripes = s.outputImage!.transformed(by: CGAffineTransform(rotationAngle: .pi / 4))
    }

    func process(_ buffer: CVPixelBuffer, look: PreviewLook, zebras: Bool, zebraLevel: Float) -> ProcessedFrame {
        let source = CIImage(cvPixelBuffer: buffer, options: [.colorSpace: NSNull()])

        toLog.inputImage = source
        let log = toLog.outputImage!

        var preview = log
        if look == .rec709 {
            // the same LUT you'll use in post, so the screen shows what Resolve will show
            toRec709.inputImage = log
            preview = toRec709.outputImage!
        }

        // highlight warning is measured on the normal image: max(R,G,B) catches a single clipped channel (skies)
        maxComponent.inputImage = source
        threshold.inputImage = maxComponent.outputImage
        threshold.threshold = zebraLevel
        let mask = threshold.outputImage!.cropped(to: source.extent)

        if zebras {
            blend.inputImage = stripes.cropped(to: source.extent)
            blend.backgroundImage = preview
            blend.maskImage = mask
            preview = blend.outputImage!
        }
        return ProcessedFrame(log: log, preview: preview, clipMask: mask)
    }

    /// Fraction of the frame (0...1) above the zebra level.
    func clipFraction(of mask: CIImage) -> Float {
        let small = mask.transformed(by: CGAffineTransform(scaleX: 0.125, y: 0.125))
        average.inputImage = small
        average.extent = small.extent
        guard let out = average.outputImage else { return 0 }
        var px = [Float](repeating: 0, count: 4)
        context.render(out, toBitmap: &px, rowBytes: 16,
                       bounds: CGRect(x: out.extent.minX, y: out.extent.minY, width: 1, height: 1),
                       format: .RGBAf, colorSpace: nil)
        return px[0]
    }
}
