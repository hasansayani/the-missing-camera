import CoreImage
import CoreMediaIO
import Observation
import QuartzCore
import SystemExtensions

/// Installs the "Lens Camera" system extension and controls whether Lens feeds it.
@Observable
final class VirtualCamera: NSObject {
    enum Status: Equatable {
        case unknown, notInstalled, working(String), needsApproval, installed, failed(String)

        var text: String {
            switch self {
            case .unknown: "Checking…"
            case .notInstalled: "Not installed"
            case .working(let what): what
            case .needsApproval: "Waiting for approval in System Settings › General › Login Items & Extensions › Camera Extensions"
            case .installed: "Installed — “Lens Camera” is available in other apps"
            case .failed(let why): why
            }
        }
    }

    static let extensionID = "local.dev.Lens.CameraExtension"

    var status: Status = .unknown
    var isSending = false
    @ObservationIgnored let sink = VirtualCameraSink()
    @ObservationIgnored private var deactivating = false

    /// CoreMediaIO lookups run off the main thread (they can trigger plug-in signature checks).
    func refreshStatus() {
        if case .working = status { return }
        Task {
            let found = await Task.detached(priority: .utility) { VirtualCameraSink.findDevice() != nil }.value
            if case .working = status { return }
            status = found ? .installed : .notInstalled
        }
    }

    func install() {
        deactivating = false
        status = .working("Installing…")
        let request = OSSystemExtensionRequest.activationRequest(forExtensionWithIdentifier: Self.extensionID, queue: .main)
        request.delegate = self
        OSSystemExtensionManager.shared.submitRequest(request)
    }

    func uninstall() {
        stopSending()
        deactivating = true
        status = .working("Removing…")
        let request = OSSystemExtensionRequest.deactivationRequest(forExtensionWithIdentifier: Self.extensionID, queue: .main)
        request.delegate = self
        OSSystemExtensionManager.shared.submitRequest(request)
    }

    /// Returns false if the Lens Camera device isn't available.
    func startSending() -> Bool {
        guard sink.connect() else { return false }
        isSending = true
        return true
    }

    func stopSending() {
        sink.disconnect()
        isSending = false
    }

    private static func explain(_ error: Error) -> String {
        guard let code = (error as? OSSystemExtensionError)?.code else { return error.localizedDescription }
        switch code {
        case .missingEntitlement:
            return "This build isn’t signed for system extensions. It needs a paid developer team and LensVirtualCamera.entitlements (see README)."
        case .unsupportedParentBundleLocation:
            return "Move Lens.app to /Applications, open it from there, then install again."
        case .extensionNotFound:
            return "The Lens Camera extension isn’t inside this copy of Lens.app."
        case .codeSignatureInvalid, .validationFailed:
            return "macOS rejected the extension’s signature. Sign both targets with your developer team."
        case .requestCanceled:
            return "Installation was cancelled."
        default:
            return error.localizedDescription
        }
    }
}

extension VirtualCamera: OSSystemExtensionRequestDelegate {
    nonisolated func request(_ request: OSSystemExtensionRequest,
                             actionForReplacingExtension existing: OSSystemExtensionProperties,
                             withExtension ext: OSSystemExtensionProperties) -> OSSystemExtensionRequest.ReplacementAction {
        .replace
    }

    nonisolated func requestNeedsUserApproval(_ request: OSSystemExtensionRequest) {
        Task { @MainActor in self.status = .needsApproval }
    }

    nonisolated func request(_ request: OSSystemExtensionRequest, didFinishWithResult result: OSSystemExtensionRequest.Result) {
        Task { @MainActor in
            if self.deactivating {
                self.status = .notInstalled
            } else {
                self.status = result == .completed ? .installed : .working("Restart your Mac to finish installing")
            }
        }
    }

    nonisolated func request(_ request: OSSystemExtensionRequest, didFailWithError error: Error) {
        Task { @MainActor in self.status = .failed(Self.explain(error)) }
    }
}

/// Pushes processed frames into the extension's sink stream through a CoreMediaIO buffer queue.
/// Frames are scaled on the GPU to the extension's fixed 1280×720 BGRA format, 30 fps max.
nonisolated final class VirtualCameraSink: FrameSink, @unchecked Sendable {
    static let width = 1280
    static let height = 720
    static let deviceName = "Lens Camera"

    private let lock = NSLock()
    private var deviceID: CMIOObjectID = 0
    private var streamID: CMIOStreamID = 0
    private var queue: CMSimpleQueue?
    private var pool: CVPixelBufferPool?
    private var lastSent: CFTimeInterval = 0

    // MARK: CoreMediaIO lookups

    private static func address(_ selector: Int) -> CMIOObjectPropertyAddress {
        CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(selector),
                                  mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                                  mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
    }

    private static func objects(of object: CMIOObjectID, _ selector: Int) -> [CMIOObjectID] {
        var addr = address(selector)
        var size: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(object, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(object, &addr, 0, nil, size, &used, &ids) == noErr else { return [] }
        return ids
    }

    private static func name(of object: CMIOObjectID) -> String? {
        var addr = address(kCMIOObjectPropertyName)
        var name: Unmanaged<CFString>?
        var used: UInt32 = 0
        let size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard CMIOObjectGetPropertyData(object, &addr, 0, nil, size, &used, &name) == noErr else { return nil }
        return name?.takeRetainedValue() as String?
    }

    private static func direction(of stream: CMIOStreamID) -> UInt32 {
        var addr = address(kCMIOStreamPropertyDirection)
        var direction: UInt32 = 0
        var used: UInt32 = 0
        CMIOObjectGetPropertyData(stream, &addr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &used, &direction)
        return direction
    }

    static func findDevice() -> CMIOObjectID? {
        objects(of: CMIOObjectID(kCMIOObjectSystemObject), kCMIOHardwarePropertyDevices)
            .first { name(of: $0) == deviceName }
    }

    // MARK: Connection

    func connect() -> Bool {
        disconnect()
        guard let device = Self.findDevice() else { return false }
        let streams = Self.objects(of: device, kCMIODevicePropertyStreams)
        // The sink is the input-direction stream (1); the extension adds it second.
        guard let sink = streams.first(where: { Self.direction(of: $0) == 1 }) ?? streams.last else { return false }

        var unmanaged: Unmanaged<CMSimpleQueue>?
        let status = CMIOStreamCopyBufferQueue(sink, { _, _, _ in }, nil, &unmanaged)
        guard status == noErr, let unmanaged else { return false }
        let queue = unmanaged.takeRetainedValue()
        guard CMIODeviceStartStream(device, sink) == noErr else { return false }

        var pool: CVPixelBufferPool?
        let attributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Self.width,
            kCVPixelBufferHeightKey as String: Self.height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
        ]
        CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &pool)

        lock.withLock {
            self.deviceID = device
            self.streamID = sink
            self.queue = queue
            self.pool = pool
        }
        return true
    }

    func disconnect() {
        let (device, stream, hadQueue) = lock.withLock { () -> (CMIOObjectID, CMIOStreamID, Bool) in
            defer { queue = nil; pool = nil; deviceID = 0; streamID = 0 }
            return (deviceID, streamID, queue != nil)
        }
        if hadQueue { CMIODeviceStopStream(device, stream) }
    }

    // MARK: Frames (called on the video queue)

    func send(_ image: CIImage) {
        let now = CACurrentMediaTime()
        let target: (CMSimpleQueue, CVPixelBufferPool)? = lock.withLock {
            guard let queue, let pool, now - lastSent >= 1.0 / 30 - 0.003 else { return nil }
            lastSent = now
            return (queue, pool)
        }
        guard let (queue, pool) = target,
              CMSimpleQueueGetCount(queue) < CMSimpleQueueGetCapacity(queue) else { return }

        var pixelBuffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixelBuffer)
        guard let pixelBuffer else { return }

        // Aspect-fill into 1280×720.
        let extent = image.extent
        let scale = max(CGFloat(Self.width) / extent.width, CGFloat(Self.height) / extent.height)
        let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let dx = (CGFloat(Self.width) - scaled.extent.width) / 2 - scaled.extent.minX
        let dy = (CGFloat(Self.height) - scaled.extent.height) / 2 - scaled.extent.minY
        let bounds = CGRect(x: 0, y: 0, width: Self.width, height: Self.height)
        GPU.context.render(scaled.transformed(by: CGAffineTransform(translationX: dx, y: dy)).cropped(to: bounds),
                           to: pixelBuffer, bounds: bounds, colorSpace: GPU.sRGB)

        var format: CMFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pixelBuffer, formatDescriptionOut: &format)
        guard let format else { return }
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30),
                                        presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
                                        decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateForImageBuffer(allocator: nil, imageBuffer: pixelBuffer, dataReady: true,
                                           makeDataReadyCallback: nil, refcon: nil, formatDescription: format,
                                           sampleTiming: &timing, sampleBufferOut: &sample)
        guard let sample else { return }
        // The queue takes ownership of one retain; the extension releases it after consuming.
        if CMSimpleQueueEnqueue(queue, element: Unmanaged.passRetained(sample).toOpaque()) != noErr {
            Unmanaged.passUnretained(sample).release()
        }
    }
}
