import AVFoundation
import ScreenCaptureKit

nonisolated struct ScreenRecordingConfig: Sendable {
    var displayID: CGDirectDisplayID?
    var windowID: CGWindowID?
    var fps: Int
    var showsCursor: Bool
    var systemAudio: Bool
    var microphoneID: String?
    var codec: VideoCodec
    var fileType: AVFileType
}

/// Screen recording through ScreenCaptureKit's SCRecordingOutput: the system writes the file with the
/// hardware encoder, so Lens never touches screen pixels. The camera appears via the floating bubble window.
@Observable
final class ScreenRecorder: NSObject {
    var displays: [SCDisplay] = []
    var windows: [SCWindow] = []
    var permissionDenied = false

    @ObservationIgnored private var stream: SCStream?
    @ObservationIgnored private var finished: ((URL, Error?) -> Void)?
    @ObservationIgnored private var outputURL: URL?
    @ObservationIgnored private let sampleQueue = DispatchQueue(label: "local.dev.Lens.screen", qos: .utility)

    func refresh() async {
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
            permissionDenied = true
            return
        }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            permissionDenied = false
            displays = content.displays
            let ownBundle = Bundle.main.bundleIdentifier
            windows = content.windows.filter {
                $0.windowLayer == 0 && $0.frame.width > 120 && $0.frame.height > 80
                    && $0.owningApplication?.bundleIdentifier != ownBundle
                    && !($0.title ?? "").isEmpty
            }
        } catch {
            permissionDenied = true
        }
    }

    /// Frame of a window in Cocoa screen coordinates (for placing the camera bubble inside it).
    func cocoaFrame(ofWindow id: CGWindowID) -> CGRect? {
        guard let window = windows.first(where: { $0.windowID == id }),
              let mainHeight = NSScreen.screens.first?.frame.height else { return nil }
        let f = window.frame
        return CGRect(x: f.minX, y: mainHeight - f.maxY, width: f.width, height: f.height)
    }

    func start(_ config: ScreenRecordingConfig, bubbleWindowID: CGWindowID?, lensWindowID: CGWindowID?,
               to url: URL, finished: @escaping (URL, Error?) -> Void) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        guard let firstDisplay = content.displays.first else { throw LensError.noDisplay }
        let bubble = bubbleWindowID.flatMap { id in content.windows.first { $0.windowID == id } }

        let filter: SCContentFilter
        var sourceRect: CGRect?
        if let windowID = config.windowID, let window = content.windows.first(where: { $0.windowID == windowID }) {
            // One window (+ the bubble), cropped to that window's frame.
            let display = content.displays.first { $0.frame.intersects(window.frame) } ?? firstDisplay
            filter = SCContentFilter(display: display, including: [window] + (bubble.map { [$0] } ?? []))
            sourceRect = window.frame.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
        } else {
            let display = content.displays.first { $0.displayID == config.displayID } ?? firstDisplay
            let lens = content.windows.filter { $0.windowID == lensWindowID }
            filter = SCContentFilter(display: display, excludingWindows: lens)
        }

        let scale = CGFloat(filter.pointPixelScale)
        let area = sourceRect?.size ?? filter.contentRect.size
        let streamConfig = SCStreamConfiguration()
        streamConfig.width = Int(area.width * scale) & ~1
        streamConfig.height = Int(area.height * scale) & ~1
        if let sourceRect { streamConfig.sourceRect = sourceRect }
        streamConfig.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(config.fps))
        streamConfig.showsCursor = config.showsCursor
        streamConfig.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        streamConfig.queueDepth = 5
        streamConfig.capturesAudio = config.systemAudio
        streamConfig.excludesCurrentProcessAudio = true
        streamConfig.captureMicrophone = config.microphoneID != nil
        streamConfig.microphoneCaptureDeviceID = config.microphoneID

        let recordingConfig = SCRecordingOutputConfiguration()
        recordingConfig.outputURL = url
        recordingConfig.outputFileType = config.fileType
        recordingConfig.videoCodecType = config.codec == .h264 ? .h264 : .hevc
        let recording = SCRecordingOutput(configuration: recordingConfig, delegate: self)

        let stream = SCStream(filter: filter, configuration: streamConfig, delegate: self)
        // A no-op screen output keeps the stream delivering; frames are IOSurface references, never copied.
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: sampleQueue)
        try stream.addRecordingOutput(recording)
        self.finished = finished
        self.outputURL = url
        self.stream = stream
        try await stream.startCapture()
    }

    func stop() async {
        guard let stream else { return }
        self.stream = nil
        try? await stream.stopCapture()
        // The recording delegate normally reports completion; this covers the case where it doesn't.
        try? await Task.sleep(for: .seconds(2))
        complete(nil)
    }

    fileprivate func complete(_ error: Error?) {
        guard let finished, let outputURL else { return }
        self.finished = nil
        self.outputURL = nil
        finished(outputURL, error)
    }
}

extension ScreenRecorder: SCRecordingOutputDelegate, SCStreamDelegate, SCStreamOutput {
    nonisolated func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        Task { @MainActor in self.complete(nil) }
    }

    nonisolated func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: any Error) {
        Task { @MainActor in self.complete(error) }
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: any Error) {
        Task { @MainActor in
            self.stream = nil
            self.complete(error)
        }
    }

    nonisolated func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {}
}
