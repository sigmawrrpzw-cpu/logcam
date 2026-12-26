import AVFoundation
import Photos
import SwiftUI
import UIKit

enum Resolution: String, CaseIterable, Identifiable {
    case hd = "1080p"
    case uhd = "4K"
    var id: String { rawValue }
    var size: (width: Int32, height: Int32) { self == .hd ? (1920, 1080) : (3840, 2160) }
    var defaultMbps: Int { self == .hd ? 50 : 120 }
}

struct Readout {
    var iso: Float = 0
    var shutter: Double = 0     // seconds
    var kelvin: Float = 0
    var lens: Float = 0
    var meterOffset: Float = 0  // AE: how far the scene is from the target (EV)
    var clip: Float = 0         // fraction of frame above the zebra level
    var dropped = 0
    var format = "—"
}

/// Small lock box so the video queue can read UI settings without racing the main thread.
final class Locked<T> {
    private var value: T
    private let lock = NSLock()
    init(_ value: T) { self.value = value }
    func get() -> T { lock.lock(); defer { lock.unlock() }; return value }
    func set(_ v: T) { lock.lock(); value = v; lock.unlock() }
}

final class CameraController: NSObject, ObservableObject {
    // MARK: format
    @Published var resolution: Resolution = .hd { didSet { bitrateMbps = resolution.defaultMbps; applyFormat() } }
    @Published var fps = 25 { didSet { applyFormat(); if !manualExposure { shutterDenominator = Double(fps * 2) } } }
    @Published var codec: Recorder.Codec = Recorder.supportsHEVC10 ? .hevc10 : .hevc8
    @Published var bitrateMbps = Resolution.hd.defaultMbps
    @Published var videoHDR = true { didSet { applyFormat() } }       // Apple's "extended dynamic range" (≤30 fps)
    @Published var stabilization = false { didSet { applyFormat() } }
    @Published var saveToPhotos = true

    // MARK: monitoring
    @Published var previewLook: PreviewLook = .rec709 { didSet { syncOptions() } }
    @Published var zebras = true { didSet { syncOptions() } }
    @Published var zebraLevel: Float = 0.95 { didSet { syncOptions() } }

    // MARK: exposure
    @Published var manualExposure = false { didSet { applyExposure() } }
    @Published var evBias: Float = -1.0 { didSet { applyExposure() } }  // default: protect highlights
    @Published var highlightProtect = true { didSet { protectOffset = 0; applyExposure() } }
    @Published var iso: Float = 100 { didSet { applyExposure() } }
    @Published var shutterDenominator: Double = 50 { didSet { applyExposure() } } // 1/x s

    // MARK: white balance / focus
    @Published var wbLocked = false { didSet { applyWhiteBalance() } }
    @Published var wbKelvin: Float = 5600 { didSet { capturedGains = nil; applyWhiteBalance() } }
    private var capturedGains: AVCaptureDevice.WhiteBalanceGains? // set by "Lock current", keeps the exact tint
    @Published var manualFocus = false { didSet { applyFocus() } }
    @Published var lensPosition: Float = 0.5 { didSet { applyFocus() } }

    // MARK: state
    @Published private(set) var readout = Readout()
    @Published private(set) var isoRange: ClosedRange<Float> = 25...1600
    @Published private(set) var isRecording = false
    @Published private(set) var recordSeconds = 0
    @Published var message: String?

    let processor: FrameProcessor
    let preview: PreviewRenderer

    private let session = AVCaptureSession()
    private var device: AVCaptureDevice?
    private let videoOutput = AVCaptureVideoDataOutput()
    private let audioOutput = AVCaptureAudioDataOutput()
    private let sessionQueue = DispatchQueue(label: "logdash.session")
    private let videoQueue = DispatchQueue(label: "logdash.video", qos: .userInteractive)
    private let options = Locked((look: PreviewLook.rec709, zebras: true, level: Float(0.95)))
    private var protectOffset: Float = 0

    // video-queue only
    private var recorder: Recorder?
    private var lastAudioFormat: CMFormatDescription?
    private var frameIndex = 0
    private var droppedByCapture = 0

    private var uiTimer: Timer?
    private var recordStart: Date?

    override init() {
        let p = FrameProcessor()
        processor = p
        preview = PreviewRenderer(device: p.device, context: p.context)
        super.init()
        // iOS stops the camera when you leave the app, so close the file properly first
        NotificationCenter.default.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.isRecording else { return }
            self.stopRecording()
        }
    }

    // MARK: - setup

    func start() {
        AVCaptureDevice.requestAccess(for: .video) { video in
            AVCaptureDevice.requestAccess(for: .audio) { audio in
                guard video else {
                    DispatchQueue.main.async { self.message = "Camera access is off. Settings → Log Dash → Camera." }
                    return
                }
                self.sessionQueue.async {
                    self.configureSession(audio: audio)
                    self.session.startRunning()
                    DispatchQueue.main.async { self.applyFormat(); self.startUITimer() }
                }
            }
        }
    }

    private func configureSession(audio: Bool) {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .inputPriority // we pick device.activeFormat ourselves
        session.automaticallyConfiguresCaptureDeviceForWideColor = false // stay Rec.709, not P3
        guard let cam = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: cam), session.canAddInput(input) else {
            DispatchQueue.main.async { self.message = "No back camera found" }
            return
        }
        session.addInput(input)
        device = cam

        videoOutput.alwaysDiscardsLateVideoFrames = true
        videoOutput.setSampleBufferDelegate(self, queue: videoQueue)
        if session.canAddOutput(videoOutput) { session.addOutput(videoOutput) }

        if audio, let mic = AVCaptureDevice.default(for: .audio),
           let micInput = try? AVCaptureDeviceInput(device: mic), session.canAddInput(micInput) {
            session.addInput(micInput)
            audioOutput.setSampleBufferDelegate(self, queue: videoQueue)
            if session.canAddOutput(audioOutput) { session.addOutput(audioOutput) }
        }
    }

    private func configure(_ d: AVCaptureDevice, _ body: () -> Void) {
        do {
            try d.lockForConfiguration()
            body()
            d.unlockForConfiguration()
        } catch {
            DispatchQueue.main.async { self.message = "Camera busy: \(error.localizedDescription)" }
        }
    }

    // MARK: - format

    func applyFormat() {
        guard !isRecording else { return }
        let res = resolution, fps = fps, hdr = videoHDR, stab = stabilization
        sessionQueue.async { [self] in
            guard let d = device else { return }
            let want = res.size
            let candidates = d.formats.filter { f in
                let dim = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
                let sub = CMFormatDescriptionGetMediaSubType(f.formatDescription)
                return dim.width == want.width && dim.height == want.height
                    && (sub == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange || sub == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
                    && f.videoSupportedFrameRateRanges.contains { $0.minFrameRate <= Double(fps) && Double(fps) <= $0.maxFrameRate }
            }
            // prefer: not binned > full range (0-255 instead of 16-235 = more 8-bit codes) > supports video HDR
            func score(_ f: AVCaptureDevice.Format) -> Int {
                (f.isVideoBinned ? 0 : 4)
                    + (CMFormatDescriptionGetMediaSubType(f.formatDescription) == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange ? 2 : 0)
                    + (f.isVideoHDRSupported ? 1 : 0)
            }
            guard let format = candidates.max(by: { score($0) < score($1) }) else {
                DispatchQueue.main.async { self.message = "\(res.rawValue) \(fps) fps isn't available on this camera" }
                return
            }
            session.beginConfiguration()
            configure(d) {
                d.activeFormat = format
                if format.supportedColorSpaces.contains(.sRGB) { d.activeColorSpace = .sRGB }
                let frame = CMTime(value: 1, timescale: CMTimeScale(fps))
                d.activeVideoMinFrameDuration = frame
                d.activeVideoMaxFrameDuration = frame
                if format.isVideoHDRSupported {
                    d.automaticallyAdjustsVideoHDREnabled = false
                    d.isVideoHDREnabled = hdr
                }
            }
            videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String:
                                            CMFormatDescriptionGetMediaSubType(format.formatDescription)]
            if let c = videoOutput.connection(with: .video), c.isVideoStabilizationSupported {
                c.preferredVideoStabilizationMode = stab ? .standard : .off
            }
            session.commitConfiguration()

            let full = CMFormatDescriptionGetMediaSubType(format.formatDescription) == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
            let hdrOn = format.isVideoHDRSupported && hdr
            let range = format.minISO...format.maxISO
            DispatchQueue.main.async {
                self.isoRange = range
                self.readout.format = "\(res.rawValue)\(fps) \(full ? "full" : "video")-range\(hdrOn ? " EDR" : "")"
            }
        }
        // a new activeFormat resets exposure / WB / focus, so re-apply ours (same serial queue = runs after)
        applyExposure(); applyWhiteBalance(); applyFocus()
    }

    // MARK: - exposure / WB / focus

    func applyExposure() {
        let manual = manualExposure, iso = iso, den = shutterDenominator, bias = evBias + protectOffset
        sessionQueue.async { [self] in
            guard let d = device else { return }
            configure(d) {
                if manual {
                    let f = d.activeFormat
                    let isoC = min(max(iso, f.minISO), f.maxISO)
                    // shutter can't be longer than one frame, or the frame rate drops
                    let longest = CMTimeMinimum(f.maxExposureDuration, d.activeVideoMaxFrameDuration)
                    let dur = CMTimeClampToRange(CMTime(seconds: 1 / den, preferredTimescale: 1_000_000),
                                                 range: CMTimeRange(start: f.minExposureDuration, end: longest))
                    d.setExposureModeCustom(duration: dur, iso: isoC, completionHandler: nil)
                } else {
                    d.exposureMode = .continuousAutoExposure
                    d.setExposureTargetBias(min(max(bias, d.minExposureTargetBias), d.maxExposureTargetBias), completionHandler: nil)
                }
            }
        }
    }

    /// Copy what auto-exposure chose into the manual sliders, then switch to manual (a "lock AE" button).
    func lockCurrentExposure() {
        guard let d = device else { return }
        iso = d.iso
        let seconds = d.exposureDuration.seconds
        guard seconds.isFinite, seconds > 0 else { return }
        shutterDenominator = 1 / seconds
        manualExposure = true
    }

    func applyWhiteBalance() {
        let locked = wbLocked, kelvin = wbKelvin, captured = capturedGains
        sessionQueue.async { [self] in
            guard let d = device else { return }
            configure(d) {
                if locked {
                    let g = captured ?? d.deviceWhiteBalanceGains(for: .init(temperature: kelvin, tint: 0))
                    d.setWhiteBalanceModeLocked(with: Self.valid(g, for: d), completionHandler: nil)
                } else if d.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
                    d.whiteBalanceMode = .continuousAutoWhiteBalance
                }
            }
        }
    }

    /// Lock WB at whatever auto-WB currently sees.
    func lockCurrentWhiteBalance() {
        guard let d = device else { return }
        let gains = Self.valid(d.deviceWhiteBalanceGains, for: d)
        wbKelvin = (d.temperatureAndTintValues(for: gains).temperature / 50).rounded() * 50
        capturedGains = gains
        wbLocked = true
    }

    /// AVFoundation throws an exception for gains outside 1...max, which can happen before the first frame.
    private static func valid(_ gains: AVCaptureDevice.WhiteBalanceGains, for d: AVCaptureDevice) -> AVCaptureDevice.WhiteBalanceGains {
        var g = gains
        let top = d.maxWhiteBalanceGain
        g.redGain = min(max(g.redGain, 1), top)
        g.greenGain = min(max(g.greenGain, 1), top)
        g.blueGain = min(max(g.blueGain, 1), top)
        return g
    }

    func applyFocus() {
        let manual = manualFocus, lens = lensPosition
        sessionQueue.async { [self] in
            guard let d = device else { return }
            configure(d) {
                if manual, d.isLockingFocusWithCustomLensPositionSupported {
                    d.setFocusModeLocked(lensPosition: lens, completionHandler: nil)
                } else if d.isFocusModeSupported(.continuousAutoFocus) {
                    d.focusMode = .continuousAutoFocus
                }
            }
        }
    }

    // MARK: - recording

    func toggleRecording() { isRecording ? stopRecording() : startRecording() }

    private func startRecording() {
        guard let d = device else { return }
        let dim = CMVideoFormatDescriptionGetDimensions(d.activeFormat.formatDescription)
        let codec = codec, fps = fps, mbps = bitrateMbps
        let url = Self.newClipURL()
        isRecording = true
        recordSeconds = 0
        recordStart = Date()
        videoQueue.async { [self] in
            do {
                recorder = try Recorder(url: url, width: Int(dim.width), height: Int(dim.height), fps: fps,
                                        codec: codec, bitrateMbps: mbps, audioFormat: lastAudioFormat)
                droppedByCapture = 0
            } catch {
                DispatchQueue.main.async {
                    self.isRecording = false
                    self.message = "Can't record \(codec.rawValue): \(error.localizedDescription)"
                }
            }
        }
    }

    private func stopRecording() {
        isRecording = false
        recordStart = nil
        let save = saveToPhotos
        let task = UIApplication.shared.beginBackgroundTask() // time to finish the file if the app is closing
        let endTask = { DispatchQueue.main.async { UIApplication.shared.endBackgroundTask(task) } }
        videoQueue.async { [self] in
            guard let r = recorder else { endTask(); return }
            recorder = nil
            let dropped = r.droppedFrames + droppedByCapture
            r.finish { url, error in
                DispatchQueue.main.async {
                    if let url {
                        self.message = "Saved \(url.lastPathComponent)" + (dropped > 0 ? " — \(dropped) dropped frames!" : "")
                        if save { Self.saveToPhotoLibrary(url) }
                    } else {
                        self.message = "Recording failed: \(error?.localizedDescription ?? "unknown")"
                    }
                }
                endTask()
            }
        }
    }

    private static func newClipURL() -> URL {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd_HHmmss"
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("LogDash_\(f.string(from: Date())).mov")
    }

    private static func saveToPhotoLibrary(_ url: URL) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else { return }
            PHPhotoLibrary.shared().performChanges {
                PHAssetCreationRequest.creationRequestForAssetFromVideo(atFileURL: url)
            }
        }
    }

    // MARK: - readouts + highlight protection

    private func syncOptions() { options.set((previewLook, zebras, zebraLevel)) }

    private func startUITimer() {
        uiTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in self?.tick() }
    }

    private func tick() {
        guard let d = device else { return }
        readout.iso = d.iso
        let shutter = d.exposureDuration.seconds
        readout.shutter = shutter.isFinite ? shutter : 0 // not a number until the camera is running
        readout.kelvin = d.temperatureAndTintValues(for: Self.valid(d.deviceWhiteBalanceGains, for: d)).temperature
        readout.lens = d.lensPosition
        readout.meterOffset = d.exposureTargetOffset
        if let s = recordStart { recordSeconds = Int(Date().timeIntervalSince(s)) }

        // Highlight protect: in auto exposure, pull exposure down until < 0.3 % of the frame is clipping,
        // let it back up toward your EV bias when clear. Frozen while recording so exposure doesn't pump.
        guard highlightProtect, !manualExposure, !isRecording else { return }
        let clip = readout.clip
        let old = protectOffset
        if clip > 0.003 { protectOffset = max(protectOffset - 0.1, -3) }
        else if clip < 0.0005 { protectOffset = min(protectOffset + 0.1, 0) }
        if protectOffset != old { applyExposure() }
    }

    var effectiveBias: Float { evBias + protectOffset }
}

// MARK: - frames

extension CameraController: AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if output === audioOutput {
            lastAudioFormat = CMSampleBufferGetFormatDescription(sampleBuffer)
            recorder?.appendAudio(sampleBuffer)
            return
        }
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let opts = options.get()
        let frame = processor.process(pixelBuffer, look: opts.look, zebras: opts.zebras, zebraLevel: opts.level)
        recorder?.appendVideo(frame.log, at: CMSampleBufferGetPresentationTimeStamp(sampleBuffer), context: processor.context)
        preview.show(frame.preview)

        frameIndex += 1
        if frameIndex % 8 == 0 {
            let clip = processor.clipFraction(of: frame.clipMask)
            let dropped = (recorder?.droppedFrames ?? 0) + droppedByCapture
            DispatchQueue.main.async { self.readout.clip = clip; self.readout.dropped = dropped }
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didDrop sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if output === videoOutput, recorder != nil { droppedByCapture += 1 }
    }
}
