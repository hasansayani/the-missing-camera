import AVFoundation
import CoreImage
import os

/// Something that can show processed frames (the Metal viewfinder).
nonisolated protocol FrameDisplay: AnyObject, Sendable {
    func display(_ image: CIImage, mirrored: Bool, checkerboard: Bool)
}

/// Something that consumes processed frames (the virtual camera).
nonisolated protocol FrameSink: AnyObject, Sendable {
    func send(_ image: CIImage)
}

/// Receives raw camera frames only when a feature needs pixels. All work is on the GPU:
/// the CPU only routes buffers. With nothing enabled, this output is detached from the session.
nonisolated final class FrameProcessor: NSObject, @unchecked Sendable {
    let videoOutput = AVCaptureVideoDataOutput()
    let audioOutput = AVCaptureAudioDataOutput()
    private let videoQueue = DispatchQueue(label: "local.dev.Lens.video", qos: .userInteractive)
    private let audioQueue = DispatchQueue(label: "local.dev.Lens.audio", qos: .userInteractive)

    private struct State {
        var pipeline = ImagePipeline()
        var monitor = MonitorOptions()
        var recorder: AssetRecorder?
        var display: FrameDisplay?
        var sink: FrameSink?
    }
    private let state = OSAllocatedUnfairLock(uncheckedState: State())
    private let segmenter = PersonSegmenter()
    private var frameCount = 0
    private var lastPTS: CMTime = .invalid
    private var histogramPixels = [Float](repeating: 0, count: 64 * 4)

    var onHistogram: (@Sendable ([Float]) -> Void)?

    override init() {
        super.init()
        // Camera-native 4:2:0: no conversion before the GPU or the encoder.
        videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
        videoOutput.alwaysDiscardsLateVideoFrames = true   // never queue frames: memory stays flat under load
        videoOutput.setSampleBufferDelegate(self, queue: videoQueue)
        audioOutput.setSampleBufferDelegate(self, queue: audioQueue)
    }

    func update(pipeline: ImagePipeline, monitor: MonitorOptions) {
        state.withLock { $0.pipeline = pipeline; $0.monitor = monitor }
    }
    func setRecorder(_ recorder: AssetRecorder?) { state.withLock { $0.recorder = recorder } }
    func setDisplay(_ display: FrameDisplay?) { state.withLock { $0.display = display } }
    func setSink(_ sink: FrameSink?) { state.withLock { $0.sink = sink } }
    func clearDisplay(_ display: FrameDisplay) {
        state.withLock { if $0.display === display { $0.display = nil } }
    }

    private func histogram(of image: CIImage) -> [Float] {
        let small = Monitor.luma(image).transformed(by: CGAffineTransform(scaleX: 0.25, y: 0.25))
        let hist = small.applyingFilter("CIAreaHistogram", parameters: [
            kCIInputExtentKey: CIVector(cgRect: small.extent), "inputCount": 64, kCIInputScaleKey: 1,
        ])
        GPU.context.render(hist, toBitmap: &histogramPixels, rowBytes: 64 * 16,
                           bounds: CGRect(x: 0, y: 0, width: 64, height: 1), format: .RGBAf, colorSpace: nil)
        let bins = stride(from: 0, to: 256, by: 4).map { histogramPixels[$0] }
        let peak = max(bins.max() ?? 0, 1e-6)
        return bins.map { $0 / peak }
    }
}

extension FrameProcessor: AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        if output === audioOutput {
            state.withLock { $0.recorder }?.appendAudio(sample)
            return
        }
        guard let pixels = CMSampleBufferGetImageBuffer(sample) else { return }
        let pts = CMSampleBufferGetPresentationTimeStamp(sample)
        let s = state.withLock { $0 }
        frameCount &+= 1

        // Segment at ~10–15 Hz and reuse the matte in between: Vision's cost is per call, and a
        // person matte at that rate still looks continuous (the sequence handler smooths it).
        let interval = lastPTS.isValid ? (pts - lastPTS).seconds : 1.0 / 30
        lastPTS = pts
        let every = interval < 1.0 / 45 ? 3 : interval < 1.0 / 20 ? 2 : 1

        var source = CIImage(cvPixelBuffer: pixels)
        if let background = s.pipeline.background,
           let mask = segmenter.mask(for: pixels, quality: background.quality, every: every) {
            source = s.pipeline.composite(source, mask: mask)
        }
        let alters = s.pipeline.altersImage
        let processed = alters ? s.pipeline.apply(source) : source
        let transparent = s.pipeline.background?.transparent == true

        if let recorder = s.recorder, recorder.wantsFrame(at: pts) {
            if alters {
                // Custom output sizes make the processed frame differ from the sensor size.
                let w = Int(processed.extent.width), h = Int(processed.extent.height)
                if let out = recorder.makePixelBuffer(width: w, height: h, pts: pts) {
                    GPU.context.render(processed, to: out, bounds: CGRect(x: 0, y: 0, width: w, height: h),
                                       colorSpace: transparent ? GPU.sRGB : GPU.rec709)
                    recorder.appendVideo(out, pts: pts)
                }
            } else {
                recorder.appendVideo(pixels, pts: pts)   // zero-copy: the camera buffer goes straight to the encoder
            }
        }

        s.sink?.send(processed)

        if s.monitor.histogram, frameCount % 5 == 0, let onHistogram {
            onHistogram(histogram(of: processed))
        }

        if let display = s.display {
            var shown = processed
            if s.monitor.zebras { shown = Monitor.zebras(shown, level: s.monitor.zebraLevel) }
            if s.monitor.peaking { shown = Monitor.peaking(shown) }
            display.display(shown, mirrored: s.monitor.mirror, checkerboard: transparent)
        }
    }
}
