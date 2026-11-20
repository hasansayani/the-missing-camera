import AVFoundation
import ImageIO
import UniformTypeIdentifiers
import VideoToolbox

nonisolated struct EngineConfiguration: Sendable, Equatable {
    var mode: CaptureMode
    var videoDeviceID: String?
    var audioDeviceID: String?
    var dims: Dims?
    var fps: Double
    var useCamera: Bool
    var useMicrophone: Bool
    /// Attach the frame-processing outputs (filters, overlays, Time-lapse, Slo-mo, virtual camera).
    var videoData: Bool
    var audioData: Bool
    var features = FeatureSettings()
}

/// iOS camera features that macOS exposes (mostly through Continuity Camera). Applied only where supported.
nonisolated struct FeatureSettings: Sendable, Equatable {
    var colorSpace: ColorSpaceSetting = .sRGB
    var autoFrameRate = false
    var cinematic = false
    var cinematicAperture: Float = 2.8
    var responsiveCapture = true
}

nonisolated struct RecordingOptions: Sendable {
    var codec: VideoCodec
    var bitrate: Int?
    var fps: Double
    var channels: AudioChannels
    var audioFormat: AudioFormat
    /// Record exactly this many fps when the camera runs faster (custom frame rates).
    var frameRateLimit: Double? = nil
    var alpha = false
}

nonisolated enum RecordingTarget: Sendable {
    case movieFile
    case audioFile
    case writer(AVFileType, AssetRecorder.Timing)
}

nonisolated struct DeviceCapabilities: Sendable, Equatable {
    var focusPoint = false
    var exposurePoint = false
    var focusLock = false
    var exposureLock = false
    var whiteBalanceLock = false
    var centerStage = false
    // iPhone / Continuity Camera features
    var isContinuity = false
    var flashModes: [FlashSetting] = []
    var torch = false
    var responsiveCapture = false
    var colorSpaces: [ColorSpaceSetting] = []
    var autoFrameRate = false
    var cinematic = false
    var apertureRange: ClosedRange<Float>?
    var reactions: [String] = []
    var portraitEffect = false
    var studioLight = false
    var backgroundReplacement = false
    var minimumFocusDistance = 0
    var deskViewCompanion: String?
}

/// The Reactions an app can trigger (shown in the video like on iOS/FaceTime).
nonisolated enum ReactionInfo {
    static let all: [(raw: String, title: String, symbol: String)] = [
        (AVCaptureReactionType.thumbsUp.rawValue, "Thumbs Up", "hand.thumbsup.fill"),
        (AVCaptureReactionType.thumbsDown.rawValue, "Thumbs Down", "hand.thumbsdown.fill"),
        (AVCaptureReactionType.balloons.rawValue, "Balloons", "balloon.2.fill"),
        (AVCaptureReactionType.heart.rawValue, "Hearts", "heart.fill"),
        (AVCaptureReactionType.fireworks.rawValue, "Fireworks", "fireworks"),
        (AVCaptureReactionType.rain.rawValue, "Rain", "cloud.rain.fill"),
        (AVCaptureReactionType.confetti.rawValue, "Confetti", "party.popper.fill"),
        (AVCaptureReactionType.lasers.rawValue, "Lasers", "rays"),
    ]
}

/// Owns the AVCaptureSession. Every session mutation happens on one serial queue,
/// so the UI thread never blocks on camera hardware.
nonisolated final class CaptureEngine: NSObject, @unchecked Sendable {
    let session = AVCaptureSession()
    let processor = FrameProcessor()

    private let queue = DispatchQueue(label: "local.dev.Lens.session", qos: .userInitiated)
    private let photoOutput = AVCapturePhotoOutput()
    private let movieOutput = AVCaptureMovieFileOutput()
    private let audioFileOutput = AVCaptureAudioFileOutput()
    private var videoInput: AVCaptureDeviceInput?
    private var audioInput: AVCaptureDeviceInput?
    private var inFlightPhotos: [Int64: PhotoCaptureDelegate] = [:]
    private var recordingFinished: (@Sendable (URL, Error?) -> Void)?
    private var writer: AssetRecorder?

    private func onQueue<T>(_ work: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { cont in
            queue.async { cont.resume(with: Result { try work() }) }
        }
    }

    // MARK: Session lifecycle

    func start() { queue.async { if !self.session.isRunning { self.session.startRunning() } } }
    func stop() { queue.async { if self.session.isRunning { self.session.stopRunning() } } }

    /// Returns the active video dimensions.
    @discardableResult
    func apply(_ config: EngineConfiguration) async throws -> Dims? {
        try await onQueue { try self.configure(config) }
    }

    private func configure(_ c: EngineConfiguration) throws -> Dims? {
        session.beginConfiguration()
        defer { session.commitConfiguration() }

        try swapInput(&videoInput, to: c.useCamera ? c.videoDeviceID : nil)
        try swapInput(&audioInput, to: c.useMicrophone ? c.audioDeviceID : nil)

        // Only the outputs the current mode needs stay attached: idle outputs still cost
        // buffer pools, and an attached audio output keeps the microphone running.
        attach(photoOutput, c.mode == .photo && videoInput != nil)
        attach(movieOutput, c.mode == .video && videoInput != nil)
        attach(audioFileOutput, c.mode == .audio)
        attach(processor.videoOutput, c.videoData && videoInput != nil)
        attach(processor.audioOutput, c.audioData && audioInput != nil)

        guard let device = videoInput?.device, let input = videoInput else { return nil }
        try configureFormat(device, dims: c.mode == .photo ? nil : c.dims, fps: c.fps)
        if c.mode == .photo {
            if let best = device.activeFormat.supportedMaxPhotoDimensions.max(by: { $0.width * $0.height < $1.width * $1.height }) {
                photoOutput.maxPhotoDimensions = best
            }
            photoOutput.maxPhotoQualityPrioritization = .quality
            if photoOutput.isResponsiveCaptureSupported {
                photoOutput.isResponsiveCaptureEnabled = c.features.responsiveCapture
                if photoOutput.isZeroShutterLagSupported { photoOutput.isZeroShutterLagEnabled = c.features.responsiveCapture }
            }
        }
        applyFeatures(c.features, device: device, input: input, video: c.mode.isVideo)
        let dims = DeviceCatalog.dims(of: device.activeFormat)
        let outputs = session.outputs.map { String(describing: type(of: $0)).replacingOccurrences(of: "AVCapture", with: "") }
        Log.session.info("Configured \(c.mode.rawValue, privacy: .public): \(device.localizedName, privacy: .private) \(dims.width)x\(dims.height)@\(c.fps, format: .fixed(precision: 2)) mic=\(self.audioInput != nil, privacy: .public) outputs=\(outputs.joined(separator: ","), privacy: .public)")
        return dims
    }

    /// Every setter is guarded by its "supported" check: AVFoundation throws ObjC exceptions otherwise.
    private func applyFeatures(_ f: FeatureSettings, device: AVCaptureDevice, input: AVCaptureDeviceInput, video: Bool) {
        let format = device.activeFormat
        let wantsCinematic = video && f.cinematic && format.isCinematicVideoCaptureSupported
        if input.isCinematicVideoCaptureEnabled != wantsCinematic, format.isCinematicVideoCaptureSupported || !wantsCinematic {
            input.isCinematicVideoCaptureEnabled = wantsCinematic
        }
        if wantsCinematic {
            input.simulatedAperture = min(max(f.cinematicAperture, format.minSimulatedAperture), format.maxSimulatedAperture)
        }
        guard (try? device.lockForConfiguration()) != nil else { return }
        defer { device.unlockForConfiguration() }
        if format.supportedColorSpaces.contains(f.colorSpace.avValue), device.activeColorSpace != f.colorSpace.avValue {
            device.activeColorSpace = f.colorSpace.avValue
        }
        if format.isAutoVideoFrameRateSupported, device.isAutoVideoFrameRateEnabled != (video && f.autoFrameRate) {
            device.isAutoVideoFrameRateEnabled = video && f.autoFrameRate
        }
    }

    func setTorch(level: Float) {
        queue.async {
            guard let d = self.videoInput?.device, d.hasTorch, (try? d.lockForConfiguration()) != nil else { return }
            defer { d.unlockForConfiguration() }
            if level <= 0.01 {
                if d.isTorchModeSupported(.off) { d.torchMode = .off }
            } else if d.isTorchAvailable {
                try? d.setTorchModeOn(level: min(level, AVCaptureDevice.maxAvailableTorchLevel))
            }
        }
    }

    func performReaction(_ raw: String) {
        queue.async {
            guard let d = self.videoInput?.device, d.canPerformReactionEffects else { return }
            d.performEffect(for: AVCaptureReactionType(rawValue: raw))
        }
    }

    private func swapInput(_ slot: inout AVCaptureDeviceInput?, to id: String?) throws {
        if slot?.device.uniqueID == id { return }
        if let old = slot { session.removeInput(old); slot = nil }
        guard let id, let device = AVCaptureDevice(uniqueID: id) else { return }
        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else { throw LensError.cannotUse(device.localizedName) }
        session.addInput(input)
        slot = input
        if device.hasMediaType(.video) { observeFormat(of: device) }
    }

    private var formatObservation: NSKeyValueObservation?

    /// Continuity Camera (and Center Stage) can switch the active format on their own. Resync the
    /// photo size right away, so a later capture never meets a stale size (crash) or has to
    /// rebuild the pipeline mid-capture (error -11800).
    private func observeFormat(of device: AVCaptureDevice) {
        formatObservation = device.observe(\.activeFormat, options: [.new]) { [weak self] device, _ in
            guard let self else { return }
            self.queue.async {
                guard self.videoInput?.device == device else { return }
                let d = DeviceCatalog.dims(of: device.activeFormat)
                Log.device.notice("\(device.localizedName, privacy: .private) switched format → \(d.width)x\(d.height)")
                if self.session.outputs.contains(self.photoOutput) { _ = self.validPhotoDimensions() }
            }
        }
    }

    private func attach(_ output: AVCaptureOutput, _ wanted: Bool) {
        let present = session.outputs.contains(output)
        if wanted, !present, session.canAddOutput(output) { session.addOutput(output) }
        if !wanted, present { session.removeOutput(output) }
    }

    /// `dims == nil` means photo mode: the largest format, at up to 30 fps.
    private func configureFormat(_ device: AVCaptureDevice, dims: Dims?, fps: Double) throws {
        let target: AVCaptureDevice.Format?
        if let dims {
            let matching = device.formats.filter {
                DeviceCatalog.dims(of: $0) == dims && DeviceCatalog.range(in: $0, for: fps) != nil
            }
            // Prefer 4:2:0 video-range: it's what the hardware encoders consume natively.
            target = matching.first {
                CMFormatDescriptionGetMediaSubType($0.formatDescription) == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            } ?? matching.first
        } else {
            target = device.formats.max { DeviceCatalog.dims(of: $0) < DeviceCatalog.dims(of: $1) }
        }
        guard let target else { return }

        let maxRate = target.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 30
        let wanted = dims == nil ? min(30, maxRate) : fps
        guard let range = DeviceCatalog.range(in: target, for: wanted) else { return }

        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        if device.activeFormat != target { device.activeFormat = target }

        let duration: CMTime
        if abs(range.maxFrameRate - wanted) < 0.01 { duration = range.minFrameDuration }
        else if abs(range.minFrameRate - wanted) < 0.01 { duration = range.maxFrameDuration }
        else { duration = CMTime(value: 1000, timescale: CMTimeScale((wanted * 1000).rounded())) }
        // Lock min == max: a constant frame rate, like iOS. Without it, low light drops fps.
        device.activeVideoMinFrameDuration = duration
        device.activeVideoMaxFrameDuration = duration
    }

    /// On macOS the movie output doesn't list its codecs, so ask VideoToolbox which encoders
    /// this Mac really has (value: hardware-accelerated or not).
    static let encoders: [VideoCodec: Bool] = {
        var list: CFArray?
        guard VTCopyVideoEncoderList(nil, &list) == noErr, let entries = list as? [[String: Any]] else {
            return [.h264: true]
        }
        var result: [VideoCodec: Bool] = [:]
        for entry in entries {
            guard let type = (entry[kVTVideoEncoderList_CodecType as String] as? NSNumber)?.uint32Value,
                  let codec = VideoCodec.allCases.first(where: { $0.fourCC == type }) else { continue }
            let hardware = (entry[kVTVideoEncoderList_IsHardwareAccelerated as String] as? Bool) ?? false
            result[codec] = (result[codec] ?? false) || hardware
        }
        return result.isEmpty ? [.h264: true] : result
    }()

    func availableCodecs() -> [VideoCodec] {
        VideoCodec.allCases.filter { Self.encoders[$0] != nil }
    }

    // MARK: Device controls (what macOS exposes: points of interest, AE/AF/AWB lock, Center Stage)

    func capabilities() async -> DeviceCapabilities {
        (try? await onQueue {
            guard let d = self.videoInput?.device, let input = self.videoInput else { return DeviceCapabilities() }
            let f = d.activeFormat
            var caps = DeviceCapabilities(
                focusPoint: d.isFocusPointOfInterestSupported,
                exposurePoint: d.isExposurePointOfInterestSupported,
                focusLock: d.isFocusModeSupported(.locked) || d.isFocusModeSupported(.autoFocus),
                exposureLock: d.isExposureModeSupported(.locked),
                whiteBalanceLock: d.isWhiteBalanceModeSupported(.locked),
                centerStage: f.isCenterStageSupported)
            caps.isContinuity = d.deviceType == .continuityCamera
            let photoAttached = self.session.outputs.contains(self.photoOutput)
            if photoAttached {
                let modes = self.photoOutput.supportedFlashModes
                caps.flashModes = modes.count > 1 ? FlashSetting.allCases.filter { modes.contains($0.avMode) } : []
                caps.responsiveCapture = self.photoOutput.isResponsiveCaptureSupported
            }
            caps.torch = d.hasTorch
            caps.colorSpaces = ColorSpaceSetting.allCases.filter { f.supportedColorSpaces.contains($0.avValue) }
            caps.autoFrameRate = f.isAutoVideoFrameRateSupported
            caps.cinematic = f.isCinematicVideoCaptureSupported || input.isCinematicVideoCaptureEnabled
            if f.isCinematicVideoCaptureSupported, f.maxSimulatedAperture > f.minSimulatedAperture {
                caps.apertureRange = f.minSimulatedAperture...f.maxSimulatedAperture
            }
            if f.reactionEffectsSupported {
                let available = Set(d.availableReactionTypes.map(\.rawValue))
                caps.reactions = ReactionInfo.all.map(\.raw).filter(available.contains)
            }
            caps.portraitEffect = f.isPortraitEffectSupported
            caps.studioLight = f.isStudioLightSupported
            caps.backgroundReplacement = f.isBackgroundReplacementSupported
            caps.minimumFocusDistance = d.minimumFocusDistance
            caps.deskViewCompanion = d.companionDeskViewCamera?.uniqueID
            return caps
        }) ?? DeviceCapabilities()
    }

    /// `point` uses the device's coordinate space: (0,0) top-left, (1,1) bottom-right.
    func focusAndExpose(at point: CGPoint, lock: Bool) {
        queue.async {
            guard let d = self.videoInput?.device, (try? d.lockForConfiguration()) != nil else { return }
            defer { d.unlockForConfiguration() }
            if d.isFocusPointOfInterestSupported { d.focusPointOfInterest = point }
            if lock, d.isFocusModeSupported(.autoFocus) { d.focusMode = .autoFocus }        // focus once, then hold
            else if d.isFocusModeSupported(.continuousAutoFocus) { d.focusMode = .continuousAutoFocus }
            if d.isExposurePointOfInterestSupported { d.exposurePointOfInterest = point }
            if d.isExposureModeSupported(.continuousAutoExposure) { d.exposureMode = .continuousAutoExposure }
            guard lock else { return }
            // Let auto-exposure settle on the new point, then freeze it.
            self.queue.asyncAfter(deadline: .now() + 0.7) {
                guard (try? d.lockForConfiguration()) != nil else { return }
                if d.isExposureModeSupported(.locked) { d.exposureMode = .locked }
                d.unlockForConfiguration()
            }
        }
    }

    func setWhiteBalanceLocked(_ locked: Bool) {
        queue.async {
            guard let d = self.videoInput?.device, (try? d.lockForConfiguration()) != nil else { return }
            defer { d.unlockForConfiguration() }
            let mode: AVCaptureDevice.WhiteBalanceMode = locked ? .locked : .continuousAutoWhiteBalance
            if d.isWhiteBalanceModeSupported(mode) { d.whiteBalanceMode = mode }
        }
    }

    // MARK: Audio

    /// Average power per channel in dB (about -160 to 0). Cheap: the values come from the connection.
    func audioLevels() -> [Float] {
        let conn = movieOutput.connection(with: .audio)
            ?? audioFileOutput.connection(with: .audio)
            ?? processor.audioOutput.connection(with: .audio)
        return conn?.audioChannels.map(\.averagePowerLevel) ?? []
    }

    func setInputLevel(_ level: Float) {
        queue.async {
            for output in [self.movieOutput, self.audioFileOutput, self.processor.audioOutput] as [AVCaptureOutput] {
                output.connection(with: .audio)?.audioChannels.forEach { $0.volume = level }
            }
        }
    }

    private func audioSettings(_ o: RecordingOptions) -> [String: Any] {
        var channels = 2
        if let desc = audioInput?.device.activeFormat.formatDescription,
           let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee {
            channels = Int(asbd.mChannelsPerFrame)
        }
        switch o.channels {
        case .mono: channels = 1
        case .stereo: channels = 2
        case .auto: break
        }
        switch o.audioFormat {
        case .aac:
            channels = min(max(channels, 1), 2)
            return [AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVNumberOfChannelsKey: channels,
                    AVSampleRateKey: 48_000,
                    AVEncoderBitRateKey: channels == 1 ? 128_000 : 256_000]
        case .pcm:
            return [AVFormatIDKey: kAudioFormatLinearPCM,
                    AVNumberOfChannelsKey: max(channels, 1),
                    AVSampleRateKey: 48_000,
                    AVLinearPCMBitDepthKey: 24,
                    AVLinearPCMIsFloatKey: false,
                    AVLinearPCMIsBigEndianKey: false,
                    AVLinearPCMIsNonInterleaved: false]
        }
    }

    private func videoSettings(_ o: RecordingOptions) -> [String: Any] {
        let codec = Self.encoders[o.codec] != nil ? o.codec : .h264
        var settings: [String: Any] = [AVVideoCodecKey: codec.avType]
        if codec.supportsBitrate, let bitrate = o.bitrate {
            settings[AVVideoCompressionPropertiesKey] = [
                AVVideoAverageBitRateKey: bitrate,
                AVVideoExpectedSourceFrameRateKey: o.fps,
            ]
        }
        return settings
    }

    // MARK: Recording

    func startRecording(to url: URL, target: RecordingTarget, options: RecordingOptions,
                        finished: @escaping @Sendable (URL, Error?) -> Void) {
        queue.async {
            self.recordingFinished = finished
            Log.recording.info("Start \(String(describing: target), privacy: .public) codec=\(options.codec.rawValue, privacy: .public) fps=\(options.fps, format: .fixed(precision: 3)) limit=\(options.frameRateLimit ?? 0, format: .fixed(precision: 3)) alpha=\(options.alpha, privacy: .public) bitrate=\(options.bitrate ?? 0)")
            switch target {
            case .audioFile:
                self.audioFileOutput.audioSettings = self.audioSettings(options)
                self.audioFileOutput.startRecording(to: url,
                                                    outputFileType: options.audioFormat == .pcm ? .wav : .m4a,
                                                    recordingDelegate: self)
            case .movieFile:
                if let video = self.movieOutput.connection(with: .video) {
                    self.movieOutput.setOutputSettings(self.videoSettings(options), for: video)
                }
                if let audio = self.movieOutput.connection(with: .audio) {
                    self.movieOutput.setOutputSettings(self.audioSettings(options), for: audio)
                }
                self.movieOutput.startRecording(to: url, recordingDelegate: self)
            case .writer(let fileType, let timing):
                do {
                    let audio: [String: Any]? = self.audioInput != nil ? self.audioSettings(options) : nil
                    let recorder = try AssetRecorder(url: url, fileType: fileType,
                                                     videoSettings: self.videoSettings(options),
                                                     audioSettings: audio, timing: timing,
                                                     frameRateLimit: options.frameRateLimit, alpha: options.alpha)
                    self.writer = recorder
                    self.processor.setRecorder(recorder)
                } catch {
                    self.finishRecording(url, error)
                }
            }
        }
    }

    func stopRecording() {
        queue.async {
            if self.movieOutput.isRecording { self.movieOutput.stopRecording() }
            if self.audioFileOutput.isRecording { self.audioFileOutput.stopRecording() }
            if let recorder = self.writer {
                self.writer = nil
                self.processor.setRecorder(nil)
                Task {
                    let error = await recorder.finish()
                    self.queue.async { self.finishRecording(recorder.url, error) }
                }
            }
        }
    }

    private func finishRecording(_ url: URL, _ error: Error?) {
        if let error {
            Log.recording.error("Finished with error: \(error.localizedDescription, privacy: .public)")
        } else {
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            Log.recording.info("Finished: \(size) bytes → \(url.lastPathComponent, privacy: .private)")
        }
        let done = recordingFinished
        recordingFinished = nil
        done?(url, error)
    }

    // MARK: Photo

    /// A photo size that the device's *current* format supports, resyncing the output if the
    /// format changed underneath us. Returns nil when the format lists no photo sizes.
    private func validPhotoDimensions() -> CMVideoDimensions? {
        guard let format = videoInput?.device.activeFormat else { return nil }
        let supported = format.supportedMaxPhotoDimensions
        guard let best = supported.max(by: { $0.width * $0.height < $1.width * $1.height }) else { return nil }
        let current = photoOutput.maxPhotoDimensions
        if supported.contains(where: { $0.width == current.width && $0.height == current.height }) { return current }
        Log.photo.notice("Active format changed: photo size \(current.width)x\(current.height) no longer supported; using \(best.width)x\(best.height)")
        photoOutput.maxPhotoDimensions = best
        return best
    }

    func capturePhoto(format: PhotoFormat, flash: FlashSetting = .off,
                      quality: PhotoQuality = .balanced) async throws -> (Data, PhotoFormat) {
        try await withCheckedThrowingContinuation { cont in
            queue.async {
                let out = self.photoOutput
                // capturePhoto(with:) throws Objective-C exceptions (which Swift can't catch) on any
                // invalid state, so validate everything against the device's *live* state first.
                guard self.session.outputs.contains(out), self.session.isRunning,
                      let connection = out.connection(with: .video), connection.isActive, connection.isEnabled else {
                    Log.photo.error("Capture refused: photo output not attached/active (running=\(self.session.isRunning, privacy: .public))")
                    cont.resume(throwing: LensError.photoFailed)
                    return
                }
                var used = format
                let settings: AVCapturePhotoSettings
                switch format {
                case .heic where out.availablePhotoCodecTypes.contains(.hevc):
                    settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.hevc])
                case .png where out.availablePhotoPixelFormatTypes.contains(kCVPixelFormatType_32BGRA):
                    settings = AVCapturePhotoSettings(format: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
                default:
                    used = .jpeg
                    settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
                }
                // Crash fix: Continuity Camera can change its active format after configuration
                // (e.g. Center Stage), making the size chosen at configure time invalid.
                if let dims = self.validPhotoDimensions() { settings.maxPhotoDimensions = dims }
                // The iPhone's real flash over Continuity Camera.
                if out.supportedFlashModes.contains(flash.avMode) { settings.flashMode = flash.avMode }
                if quality.avValue.rawValue <= out.maxPhotoQualityPrioritization.rawValue {
                    settings.photoQualityPrioritization = quality.avValue
                }
                let d = settings.maxPhotoDimensions
                Log.photo.info("Capture \(used.rawValue, privacy: .public) \(d.width)x\(d.height) flash=\(flash.rawValue, privacy: .public) quality=\(quality.rawValue, privacy: .public) device=\(self.videoInput?.device.localizedName ?? "-", privacy: .private)")

                let id = settings.uniqueID
                let delegate = PhotoCaptureDelegate(format: used) { result in
                    self.queue.async { self.inFlightPhotos[id] = nil }
                    cont.resume(with: result.map { ($0, used) })
                }
                self.inFlightPhotos[id] = delegate
                out.capturePhoto(with: settings, delegate: delegate)
            }
        }
    }
}

extension CaptureEngine: AVCaptureFileOutputRecordingDelegate {
    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo url: URL,
                    from connections: [AVCaptureConnection], error: Error?) {
        var error = error
        // AVFoundation reports some clean stops (e.g. disk-space limit) as errors with this flag set.
        if let ns = error as NSError?, ns.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool == true { error = nil }
        queue.async { self.finishRecording(url, error) }
    }
}

nonisolated final class PhotoCaptureDelegate: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    private let format: PhotoFormat
    private let done: (Result<Data, Error>) -> Void

    init(format: PhotoFormat, done: @escaping (Result<Data, Error>) -> Void) {
        self.format = format
        self.done = done
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        if let error {
            Log.photo.error("Photo failed: \(error.localizedDescription, privacy: .public)")
            done(.failure(error))
            return
        }
        let data = format == .png ? photo.cgImageRepresentation().flatMap(Self.png) : photo.fileDataRepresentation()
        done(data.map { .success($0) } ?? .failure(LensError.photoFailed))
    }

    private static func png(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }
}
