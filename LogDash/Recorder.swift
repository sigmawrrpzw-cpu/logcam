import AVFoundation
import CoreImage
import VideoToolbox

/// Writes LogDash frames + mic audio to a .mov with AVAssetWriter. Only ever touched from the video queue.
final class Recorder {
    enum Codec: String, CaseIterable, Identifiable {
        case hevc10 = "HEVC 10-bit"
        case hevc8 = "HEVC 8-bit"
        case h264 = "H.264"
        var id: String { rawValue }
    }

    /// True if this phone has a HARDWARE HEVC Main10 encoder. Not confirmed either way for iPhone 11 (A13) — the test plan checks it.
    static let supportsHEVC10: Bool = {
        var session: VTCompressionSession?
        var spec: CFDictionary?
        if #available(iOS 17.4, macOS 10.9, *) { // older iOS can't be asked to rule out a slow software encoder
            spec = [kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder: true] as CFDictionary
        }
        let status = VTCompressionSessionCreate(allocator: nil, width: 1920, height: 1080, codecType: kCMVideoCodecType_HEVC,
                                                encoderSpecification: spec, imageBufferAttributes: nil,
                                                compressedDataAllocator: nil, outputCallback: nil, refcon: nil,
                                                compressionSessionOut: &session)
        guard status == noErr, let s = session else { return false }
        defer { VTCompressionSessionInvalidate(s) }
        return VTSessionSetProperty(s, key: kVTCompressionPropertyKey_ProfileLevel,
                                    value: kVTProfileLevel_HEVC_Main10_AutoLevel) == noErr
    }()

    let url: URL
    private(set) var droppedFrames = 0
    private let writer: AVAssetWriter
    private let videoInput: AVAssetWriterInput
    private let audioInput: AVAssetWriterInput?
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let size: CGSize
    private var startTime: CMTime?

    init(url: URL, width: Int, height: Int, fps: Int, codec: Codec, bitrateMbps: Int, audioFormat: CMFormatDescription?) throws {
        self.url = url
        size = CGSize(width: width, height: height)
        writer = try AVAssetWriter(outputURL: url, fileType: .mov)

        var compression: [String: Any] = [
            AVVideoAverageBitRateKey: bitrateMbps * 1_000_000,
            AVVideoExpectedSourceFrameRateKey: fps,
            AVVideoMaxKeyFrameIntervalKey: fps, // keyframe every second: easier scrubbing in Resolve
        ]
        switch codec {
        case .hevc10: compression[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main10_AutoLevel as String
        case .hevc8: compression[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main_AutoLevel as String
        case .h264: compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel
        }
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: codec == .h264 ? AVVideoCodecType.h264 : AVVideoCodecType.hevc,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: compression,
            // tagged as plain Rec.709 so every app decodes it the same way; the LUT does the rest
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
        ]
        // AVAssetWriterInput crashes on settings the phone can't do, so ask first
        guard writer.canApply(outputSettings: videoSettings, forMediaType: .video) else {
            throw RecorderError.setup("this phone can't record with these settings")
        }
        videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        videoInput.expectsMediaDataInRealTime = true
        guard writer.canAdd(videoInput) else { throw RecorderError.setup("video settings rejected") }
        writer.add(videoInput)

        let pixelFormat = codec == .hevc10 ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
                                           : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: videoInput, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: pixelFormat,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:],
            kCVPixelBufferMetalCompatibilityKey as String: true,
        ])

        if let fmt = audioFormat,
           let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(fmt)?.pointee {
            // 24-bit PCM: no AAC generation loss, Resolve-friendly
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: max(1, Int(asbd.mChannelsPerFrame)),
                AVLinearPCMBitDepthKey: 24,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
            ])
            input.expectsMediaDataInRealTime = true
            if writer.canAdd(input) { writer.add(input); audioInput = input } else { audioInput = nil }
        } else {
            audioInput = nil
        }

        guard writer.startWriting() else { throw writer.error ?? RecorderError.setup("could not start writer") }
    }

    func appendVideo(_ image: CIImage, at time: CMTime, context: CIContext) {
        guard writer.status == .writing else { return }
        if startTime == nil {
            writer.startSession(atSourceTime: time)
            startTime = time
        }
        guard videoInput.isReadyForMoreMediaData, let pool = adaptor.pixelBufferPool else { droppedFrames += 1; return }
        var out: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out)
        guard let buffer = out else { droppedFrames += 1; return }
        CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
        context.render(image, to: buffer, bounds: CGRect(origin: .zero, size: size), colorSpace: nil)
        if !adaptor.append(buffer, withPresentationTime: time) { droppedFrames += 1 }
    }

    func appendAudio(_ sample: CMSampleBuffer) {
        guard let input = audioInput, let start = startTime, writer.status == .writing,
              CMSampleBufferGetPresentationTimeStamp(sample) >= start, input.isReadyForMoreMediaData else { return }
        input.append(sample)
    }

    func finish(_ completion: @escaping (URL?, Error?) -> Void) {
        guard startTime != nil, writer.status == .writing else {
            writer.cancelWriting()
            completion(nil, writer.error ?? RecorderError.setup("no frames recorded"))
            return
        }
        videoInput.markAsFinished()
        audioInput?.markAsFinished()
        writer.finishWriting { [writer, url] in
            completion(writer.status == .completed ? url : nil, writer.error)
        }
    }
}

enum RecorderError: LocalizedError {
    case setup(String)
    var errorDescription: String? { if case .setup(let s) = self { return s }; return nil }
}
