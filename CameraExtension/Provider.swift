import CoreMediaIO
import CoreVideo
import Foundation
import IOKit.audio

let kLensFrameRate: Int32 = 30
let kLensWidth: Int32 = 1280
let kLensHeight: Int32 = 720

private func hostTimeNanoseconds() -> UInt64 {
    UInt64(CMClockGetTime(CMClockGetHostTimeClock()).seconds * Double(NSEC_PER_SEC))
}

// MARK: Provider

final class LensProviderSource: NSObject, CMIOExtensionProviderSource {
    private(set) var provider: CMIOExtensionProvider!
    private var deviceSource: LensDeviceSource!

    init(clientQueue: DispatchQueue?) {
        super.init()
        provider = CMIOExtensionProvider(source: self, clientQueue: clientQueue)
        deviceSource = LensDeviceSource(localizedName: "Lens Camera")
        do { try provider.addDevice(deviceSource.device) } catch { fatalError("Failed to add device: \(error)") }
    }

    func connect(to client: CMIOExtensionClient) throws {}
    func disconnect(from client: CMIOExtensionClient) {}

    var availableProperties: Set<CMIOExtensionProperty> { [.providerManufacturer] }

    func providerProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionProviderProperties {
        let props = CMIOExtensionProviderProperties(dictionary: [:])
        if properties.contains(.providerManufacturer) { props.manufacturer = "Lens" }
        return props
    }

    func setProviderProperties(_ providerProperties: CMIOExtensionProviderProperties) throws {}
}

// MARK: Device

final class LensDeviceSource: NSObject, CMIOExtensionDeviceSource {
    private(set) var device: CMIOExtensionDevice!
    private var source: LensStreamSource!
    private var sink: LensSinkSource!

    private let lock = NSLock()
    private let timerQueue = DispatchQueue(label: "local.dev.Lens.CameraExtension.timer", qos: .userInteractive)
    private var timer: DispatchSourceTimer?
    private var sourceClients = 0
    private var lastSinkFrame: UInt64 = 0
    private var placeholder: CVPixelBuffer?
    private var placeholderFormat: CMFormatDescription?

    init(localizedName: String) {
        super.init()
        var description: CMFormatDescription?
        CMVideoFormatDescriptionCreate(allocator: kCFAllocatorDefault, codecType: kCVPixelFormatType_32BGRA,
                                       width: kLensWidth, height: kLensHeight, extensions: nil,
                                       formatDescriptionOut: &description)
        let frame = CMTime(value: 1, timescale: kLensFrameRate)
        let format = CMIOExtensionStreamFormat(formatDescription: description!, maxFrameDuration: frame,
                                               minFrameDuration: frame, validFrameDurations: nil)

        device = CMIOExtensionDevice(localizedName: localizedName,
                                     deviceID: UUID(uuidString: "6C454E53-0000-4000-8000-000000000001")!,
                                     legacyDeviceID: nil, source: self)
        source = LensStreamSource(name: "Lens Camera",
                                  id: UUID(uuidString: "6C454E53-0000-4000-8000-000000000002")!,
                                  format: format, owner: self)
        sink = LensSinkSource(name: "Lens Camera Input",
                              id: UUID(uuidString: "6C454E53-0000-4000-8000-000000000003")!,
                              format: format, owner: self)
        do {
            try device.addStream(source.stream)
            try device.addStream(sink.stream)
        } catch {
            fatalError("Failed to add streams: \(error)")
        }
        makePlaceholder()
    }

    var availableProperties: Set<CMIOExtensionProperty> { [.deviceTransportType, .deviceModel] }

    func deviceProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionDeviceProperties {
        let props = CMIOExtensionDeviceProperties(dictionary: [:])
        if properties.contains(.deviceTransportType) { props.transportType = Int(kIOAudioDeviceTransportTypeVirtual) }
        if properties.contains(.deviceModel) { props.model = "Lens Camera" }
        return props
    }

    func setDeviceProperties(_ deviceProperties: CMIOExtensionDeviceProperties) throws {}

    /// A dark frame shown while Lens isn't sending. Built once and reused: zero per-frame CPU.
    private func makePlaceholder() {
        let attributes: [String: Any] = [kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]]
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, Int(kLensWidth), Int(kLensHeight), kCVPixelFormatType_32BGRA,
                            attributes as CFDictionary, &buffer)
        guard let buffer else { return }
        CVPixelBufferLockBaseAddress(buffer, [])
        if let base = CVPixelBufferGetBaseAddress(buffer) {
            memset(base, 0x1C, CVPixelBufferGetDataSize(buffer))
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        var format: CMFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: buffer, formatDescriptionOut: &format)
        placeholder = buffer
        placeholderFormat = format
    }

    // Source stream lifecycle: run a placeholder clock only while someone is watching.
    func sourceStarted() {
        lock.withLock {
            sourceClients += 1
            guard timer == nil else { return }
            let timer = DispatchSource.makeTimerSource(flags: .strict, queue: timerQueue)
            timer.schedule(deadline: .now(), repeating: 1.0 / Double(kLensFrameRate), leeway: .milliseconds(4))
            timer.setEventHandler { [weak self] in self?.tick() }
            timer.resume()
            self.timer = timer
        }
    }

    func sourceStopped() {
        lock.withLock {
            sourceClients = max(0, sourceClients - 1)
            if sourceClients == 0 { timer?.cancel(); timer = nil }
        }
    }

    private func tick() {
        let now = hostTimeNanoseconds()
        // Lens is feeding live frames: nothing to do.
        if now &- lock.withLock({ lastSinkFrame }) < 500_000_000 { return }
        guard let placeholder, let placeholderFormat else { return }
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: kLensFrameRate),
                                        presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
                                        decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: placeholder, dataReady: true,
                                           makeDataReadyCallback: nil, refcon: nil, formatDescription: placeholderFormat,
                                           sampleTiming: &timing, sampleBufferOut: &sample)
        if let sample { source.stream.send(sample, discontinuity: [], hostTimeInNanoseconds: now) }
    }

    /// A frame from Lens (sink) goes straight out to every client (source).
    func forward(_ sample: CMSampleBuffer) {
        let now = hostTimeNanoseconds()
        let watching = lock.withLock { () -> Bool in
            lastSinkFrame = now
            return sourceClients > 0
        }
        if watching { source.stream.send(sample, discontinuity: [], hostTimeInNanoseconds: now) }
    }
}

// MARK: Streams

final class LensStreamSource: NSObject, CMIOExtensionStreamSource {
    private(set) var stream: CMIOExtensionStream!
    private let format: CMIOExtensionStreamFormat
    private unowned let owner: LensDeviceSource

    init(name: String, id: UUID, format: CMIOExtensionStreamFormat, owner: LensDeviceSource) {
        self.format = format
        self.owner = owner
        super.init()
        stream = CMIOExtensionStream(localizedName: name, streamID: id, direction: .source, clockType: .hostTime, source: self)
    }

    var formats: [CMIOExtensionStreamFormat] { [format] }

    var availableProperties: Set<CMIOExtensionProperty> { [.streamActiveFormatIndex, .streamFrameDuration] }

    func streamProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionStreamProperties {
        let props = CMIOExtensionStreamProperties(dictionary: [:])
        if properties.contains(.streamActiveFormatIndex) { props.activeFormatIndex = 0 }
        if properties.contains(.streamFrameDuration) { props.frameDuration = CMTime(value: 1, timescale: kLensFrameRate) }
        return props
    }

    func setStreamProperties(_ streamProperties: CMIOExtensionStreamProperties) throws {}

    func authorizedToStartStream(for client: CMIOExtensionClient) -> Bool { true }

    func startStream() throws { owner.sourceStarted() }
    func stopStream() throws { owner.sourceStopped() }
}

final class LensSinkSource: NSObject, CMIOExtensionStreamSource {
    private(set) var stream: CMIOExtensionStream!
    private let format: CMIOExtensionStreamFormat
    private unowned let owner: LensDeviceSource
    private let queue = DispatchQueue(label: "local.dev.Lens.CameraExtension.sink", qos: .userInteractive)
    private var client: CMIOExtensionClient?
    private var active = false

    init(name: String, id: UUID, format: CMIOExtensionStreamFormat, owner: LensDeviceSource) {
        self.format = format
        self.owner = owner
        super.init()
        stream = CMIOExtensionStream(localizedName: name, streamID: id, direction: .sink, clockType: .hostTime, source: self)
    }

    var formats: [CMIOExtensionStreamFormat] { [format] }

    var availableProperties: Set<CMIOExtensionProperty> {
        [.streamActiveFormatIndex, .streamFrameDuration, .streamSinkBufferQueueSize,
         .streamSinkBuffersRequiredForStartup, .streamSinkBufferUnderrunCount, .streamSinkEndOfData]
    }

    func streamProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionStreamProperties {
        let props = CMIOExtensionStreamProperties(dictionary: [:])
        if properties.contains(.streamActiveFormatIndex) { props.activeFormatIndex = 0 }
        if properties.contains(.streamFrameDuration) { props.frameDuration = CMTime(value: 1, timescale: kLensFrameRate) }
        // One buffer deep: lowest latency and memory; Lens drops frames rather than queueing.
        if properties.contains(.streamSinkBufferQueueSize) { props.sinkBufferQueueSize = 1 }
        if properties.contains(.streamSinkBuffersRequiredForStartup) { props.sinkBuffersRequiredForStartup = 1 }
        return props
    }

    func setStreamProperties(_ streamProperties: CMIOExtensionStreamProperties) throws {}

    func authorizedToStartStream(for client: CMIOExtensionClient) -> Bool {
        queue.sync { self.client = client }
        return true
    }

    func startStream() throws {
        queue.async {
            self.active = true
            self.consume()
        }
    }

    func stopStream() throws {
        queue.async { self.active = false }
    }

    private func consume() {
        guard active, let client else { return }
        stream.consumeSampleBuffer(from: client) { [weak self] sample, sequence, _, _, _ in
            guard let self else { return }
            if let sample {
                self.owner.forward(sample)
                self.stream.notifyScheduledOutputChanged(
                    CMIOExtensionScheduledOutput(sequenceNumber: sequence, hostTimeInNanoseconds: hostTimeNanoseconds()))
            }
            // Ask for the next buffer right away; back off briefly when the queue was empty.
            self.queue.asyncAfter(deadline: .now() + (sample == nil ? 0.008 : 0)) { self.consume() }
        }
    }
}
