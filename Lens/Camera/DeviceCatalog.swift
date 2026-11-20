import AVFoundation

nonisolated enum CameraKind: Int, Comparable, Sendable {
    case builtIn, iPhone, deskView, usb, captureCard, virtual, other

    static func < (a: CameraKind, b: CameraKind) -> Bool { a.rawValue < b.rawValue }

    var title: String {
        switch self {
        case .builtIn: "Built-in"
        case .iPhone: "iPhone (Continuity Camera)"
        case .deskView: "Desk View"
        case .usb: "USB Cameras"
        case .captureCard: "Capture Devices"
        case .virtual: "Virtual Cameras"
        case .other: "Other"
        }
    }

    var symbol: String {
        switch self {
        case .builtIn: "laptopcomputer"
        case .iPhone: "iphone"
        case .deskView: "doc.viewfinder"
        case .usb: "web.camera"
        case .captureCard: "cable.connector"
        case .virtual: "camera.filters"
        case .other: "camera"
        }
    }

    init(_ device: AVCaptureDevice) {
        if device.deviceType == .continuityCamera { self = .iPhone; return }
        if device.deviceType == .deskViewCamera { self = .deskView; return }
        if device.deviceType == .builtInWideAngleCamera { self = .builtIn; return }
        let name = device.localizedName.lowercased()
        switch device.transportType {
        case Self.fourCC("virt"): self = .virtual
        case Self.fourCC("bltn"): self = .builtIn
        default:
            if ["capture", "cam link", "hdmi", "sdi", "elgato hd", "ultrastudio", "decklink"].contains(where: name.contains) {
                self = .captureCard
            } else if device.transportType == Self.fourCC("usb ") {
                self = .usb
            } else if device.transportType == Self.fourCC("thun") || device.transportType == Self.fourCC("pci ") {
                self = .captureCard
            } else {
                self = .other
            }
        }
    }

    private static func fourCC(_ s: String) -> Int32 {
        Int32(bitPattern: s.utf8.reduce(0) { $0 << 8 | UInt32($1) })
    }
}

/// A lightweight, UI-friendly snapshot of a capture device.
nonisolated struct DeviceInfo: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let kind: CameraKind
    /// e.g. "4K · up to 60 fps"
    let detail: String
    let centerStage: Bool

    init(_ device: AVCaptureDevice) {
        id = device.uniqueID
        name = device.localizedName
        kind = CameraKind(device)
        if device.hasMediaType(.video), let best = DeviceCatalog.resolutions(of: device).first {
            let fps = device.formats.flatMap(\.videoSupportedFrameRateRanges).map(\.maxFrameRate).max() ?? 30
            detail = "\(best.label == best.detail ? best.detail : "\(best.label) \(best.detail)") · up to \(Int(fps.rounded())) fps"
        } else {
            detail = device.manufacturer
        }
        centerStage = device.formats.contains(where: \.isCenterStageSupported)
    }
}

nonisolated enum DeviceCatalog {
    /// `.external` covers USB/UVC webcams, HDMI capture cards and virtual cameras (OBS etc.).
    static func cameras() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .continuityCamera, .deskViewCamera, .external],
            mediaType: .video, position: .unspecified
        ).devices.filter { $0.localizedName != ownVirtualCameraName }
    }

    static func microphones() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified
        ).devices
    }

    static func dims(of format: AVCaptureDevice.Format) -> Dims {
        let d = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
        return Dims(width: d.width, height: d.height)
    }

    static func range(in format: AVCaptureDevice.Format, for fps: Double) -> AVFrameRateRange? {
        format.videoSupportedFrameRateRanges.first { $0.minFrameRate - 0.01 <= fps && fps <= $0.maxFrameRate + 0.01 }
    }

    static func resolutions(of device: AVCaptureDevice) -> [Dims] {
        Set(device.formats.map(dims(of:))).sorted(by: >)
    }

    /// High frame rates (≥ 50 fps) for Slo-mo, each with the largest resolution that supports it.
    static func slowMotionOptions(of device: AVCaptureDevice) -> [(rate: Double, size: Dims)] {
        var best: [Double: Dims] = [:]
        for size in resolutions(of: device) {
            for rate in frameRates(of: device, size: size) where rate >= 50 {
                if best[rate].map({ size > $0 }) ?? true { best[rate] = size }
            }
        }
        return best.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
    }

    /// Hide our own virtual camera from the input list, so it can't feed itself.
    static let ownVirtualCameraName = "Lens Camera"

    static let standardRates: [Double] = [24, 25, 30, 48, 50, 60, 100, 120, 240]

    /// Standard rates the camera can do at `size`, plus each range's exact maximum (e.g. 29.97).
    static func frameRates(of device: AVCaptureDevice, size: Dims) -> [Double] {
        let formats = device.formats.filter { dims(of: $0) == size }
        var rates = Set(standardRates.filter { rate in formats.contains { range(in: $0, for: rate) != nil } })
        for r in formats.flatMap(\.videoSupportedFrameRateRanges) {
            rates.insert((r.maxFrameRate * 100).rounded() / 100)
        }
        return rates.sorted()
    }
}
