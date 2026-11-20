import AVFoundation

/// AVAssetWriter-based recorder, used whenever frames must be processed or retimed:
/// filtered video, Time-lapse (frame decimation) and Slo-mo (timestamp stretching).
/// Plain video keeps using AVCaptureMovieFileOutput, the cheapest path.
nonisolated final class AssetRecorder: @unchecked Sendable {
    enum Timing: Sendable {
        case realtime
        /// `interval == nil`: automatic, iOS-style. Starts at 2 fps, halves the rate every 10 s of output.
        case timeLapse(interval: Double?)
        /// Frames shot at N fps are stamped so they play back at 30 fps.
        case slowMotion(factor: Double)
    }

    let url: URL
    private let writer: AVAssetWriter
    private let timing: Timing
    private let videoSettings: [String: Any]
    private let audioInput: AVAssetWriterInput?
    private var videoInput: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private let lock = NSLock()
    private var firstPTS: CMTime?
    private var lastKeptPTS: CMTime?
    private var framesWritten = 0
    private var finished = false
    /// Custom frame rates the camera can't run natively: keep one frame per 1/limit seconds.
    private let frameRateLimit: Double?
    private var nextDue: CMTime?
    /// Transparent video: BGRA buffers so the encoder (HEVC+Alpha / ProRes 4444) gets the alpha channel.
    private let alpha: Bool

    init(url: URL, fileType: AVFileType, videoSettings: [String: Any],
         audioSettings: [String: Any]?, timing: Timing,
         frameRateLimit: Double? = nil, alpha: Bool = false) throws {
        self.url = url
        self.timing = timing
        self.videoSettings = videoSettings
        self.frameRateLimit = frameRateLimit
        self.alpha = alpha
        writer = try AVAssetWriter(outputURL: url, fileType: fileType)
        writer.shouldOptimizeForNetworkUse = false   // no moov-atom rewrite at stop, so stopping is instant

        if case .realtime = timing, let audioSettings {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
            input.expectsMediaDataInRealTime = true
            if writer.canAdd(input) { writer.add(input); audioInput = input } else { audioInput = nil }
        } else {
            audioInput = nil
        }
    }

    private var autoInterval: Double { min(0.5 * pow(2, Double(framesWritten / 300)), 32) }

    /// Cheap pre-check so Time-lapse skips the GPU work for frames it will drop.
    func wantsFrame(at pts: CMTime) -> Bool {
        lock.withLock {
            guard !finished else { return false }
            if let limit = frameRateLimit, case .realtime = timing {
                // Drift-free decimation: schedule against an ideal clock, resync if we fall behind.
                let step = CMTime(seconds: 1 / limit, preferredTimescale: 600_000)
                let tolerance = CMTime(seconds: 0.25 / limit, preferredTimescale: 600_000)
                guard let due = nextDue else { nextDue = pts + step; return true }
                if pts + tolerance < due { return false }
                nextDue = (pts - due).seconds > 1 / limit ? pts + step : due + step
                return true
            }
            guard case .timeLapse(let fixed) = timing, let last = lastKeptPTS else { return true }
            return (pts - last).seconds >= (fixed ?? autoInterval) - 0.002
        }
    }

    /// A buffer from the writer's own pool, for rendering processed frames into (no extra allocations).
    func makePixelBuffer(width: Int, height: Int, pts: CMTime) -> CVPixelBuffer? {
        lock.withLock {
            setupIfNeeded(width: width, height: height, pts: pts)
            guard let pool = adaptor?.pixelBufferPool else { return nil }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            return buffer
        }
    }

    func appendVideo(_ buffer: CVPixelBuffer, pts: CMTime) {
        lock.withLock {
            guard !finished else { return }
            setupIfNeeded(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer), pts: pts)
            guard let input = videoInput, input.isReadyForMoreMediaData, let adaptor, let first = firstPTS else { return }
            let out: CMTime
            switch timing {
            case .realtime: out = pts
            case .timeLapse: out = CMTime(value: CMTimeValue(framesWritten), timescale: 30)
            case .slowMotion(let factor): out = CMTimeMultiplyByFloat64(pts - first, multiplier: factor)
            }
            if adaptor.append(buffer, withPresentationTime: out) {
                framesWritten += 1
                lastKeptPTS = pts
            }
        }
    }

    func appendAudio(_ sample: CMSampleBuffer) {
        lock.withLock {
            guard !finished, let input = audioInput, let first = firstPTS, input.isReadyForMoreMediaData,
                  CMSampleBufferGetPresentationTimeStamp(sample) >= first else { return }
            input.append(sample)
        }
    }

    private func setupIfNeeded(width: Int, height: Int, pts: CMTime) {
        guard videoInput == nil else { return }
        var settings = videoSettings
        settings[AVVideoWidthKey] = width
        settings[AVVideoHeightKey] = height
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = true
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: alpha ? kCVPixelFormatType_32BGRA : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
        ])
        guard writer.canAdd(input) else {
            Log.recording.error("Writer can't add a \(width)x\(height) video input")
            return
        }
        writer.add(input)
        videoInput = input
        guard writer.startWriting() else {
            Log.recording.error("Writer failed to start: \(self.writer.error?.localizedDescription ?? "unknown", privacy: .public)")
            return
        }
        Log.recording.info("Writer started \(width)x\(height) alpha=\(self.alpha, privacy: .public)")
        firstPTS = pts
        if case .realtime = timing { writer.startSession(atSourceTime: pts) } else { writer.startSession(atSourceTime: .zero) }
    }

    /// Returns nil on success.
    func finish() async -> Error? {
        lock.withLock { finished = true }
        guard writer.status == .writing, framesWritten > 0 else {
            writer.cancelWriting()
            return writer.error ?? LensError.nothingRecorded
        }
        videoInput?.markAsFinished()
        audioInput?.markAsFinished()
        await writer.finishWriting()
        return writer.status == .completed ? nil : writer.error
    }
}
