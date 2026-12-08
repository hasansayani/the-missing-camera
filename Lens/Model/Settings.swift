import AVFoundation
import Foundation

// All value types are `nonisolated` so the capture queue can use them freely
// (the target's default actor isolation is MainActor).

nonisolated enum CaptureMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case timeLapse, slowMo, video, photo, audio, screen

    var id: Self { self }

    var title: String {
        switch self {
        case .timeLapse: "TIME-LAPSE"
        case .slowMo: "SLO-MO"
        case .video: "VIDEO"
        case .photo: "PHOTO"
        case .audio: "AUDIO"
        case .screen: "SCREEN"
        }
    }

    var isAvailable: Bool { true }
    /// Modes whose shutter starts/stops a recording.
    var records: Bool { self != .photo }
    /// Modes with a video viewfinder and resolution/fps controls.
    var isVideo: Bool { self == .video || self == .timeLapse || self == .slowMo }
}

nonisolated enum TimeLapseInterval: String, CaseIterable, Codable, Sendable {
    case auto, half, one, two, five, ten, thirty
    var seconds: Double? {
        switch self {
        case .auto: nil
        case .half: 0.5
        case .one: 1
        case .two: 2
        case .five: 5
        case .ten: 10
        case .thirty: 30
        }
    }
    var label: String { seconds.map { $0 < 1 ? "½ s" : "\(Int($0)) s" } ?? "Auto" }
}

nonisolated enum AspectGuide: String, CaseIterable, Codable, Sendable {
    case off, scope, flat, vertical, portrait, square
    var ratio: CGFloat? {
        switch self {
        case .off: nil
        case .scope: 2.39
        case .flat: 1.85
        case .vertical: 9.0 / 16
        case .portrait: 4.0 / 5
        case .square: 1
        }
    }
    var label: String {
        switch self {
        case .off: "Off"
        case .scope: "2.39:1"
        case .flat: "1.85:1"
        case .vertical: "9:16"
        case .portrait: "4:5"
        case .square: "1:1"
        }
    }
}

nonisolated struct Dims: Codable, Hashable, Comparable, Sendable {
    var width: Int32
    var height: Int32

    var area: Int { Int(width) * Int(height) }
    static func < (a: Dims, b: Dims) -> Bool { a.area < b.area }

    var label: String {
        if width >= 7680 { return "8K" }
        if width >= 3840 { return "4K" }
        if height == 1080 || height == 1088 { return "HD" }
        if height == 720 { return "720p" }
        return "\(width)×\(height)"
    }
    var detail: String { "\(width)×\(height)" }
}

nonisolated enum VideoCodec: String, CaseIterable, Identifiable, Codable, Sendable {
    case h264, hevc, hevcAlpha, proRes422Proxy, proRes422LT, proRes422, proRes422HQ, proRes4444
    var id: Self { self }

    var avType: AVVideoCodecType {
        switch self {
        case .h264: .h264
        case .hevc: .hevc
        case .hevcAlpha: .hevcWithAlpha
        case .proRes422Proxy: .proRes422Proxy
        case .proRes422LT: .proRes422LT
        case .proRes422: .proRes422
        case .proRes422HQ: .proRes422HQ
        case .proRes4444: .proRes4444
        }
    }

    var label: String {
        switch self {
        case .h264: "H.264"
        case .hevc: "HEVC"
        case .hevcAlpha: "HEVC + Alpha"
        case .proRes422Proxy: "ProRes Proxy"
        case .proRes422LT: "ProRes LT"
        case .proRes422: "ProRes 422"
        case .proRes422HQ: "ProRes HQ"
        case .proRes4444: "ProRes 4444"
        }
    }

    /// The four-character code VideoToolbox uses for this codec ('avc1', 'hvc1', 'apcn', …).
    var fourCC: UInt32 { avType.rawValue.utf8.reduce(0) { $0 << 8 | UInt32($1) } }

    var isProRes: Bool { rawValue.hasPrefix("proRes") }
    /// ProRes is fixed-quality and cannot go in an MP4 container; alpha video needs MOV.
    var supportsBitrate: Bool { !isProRes }
    var supportsMP4: Bool { !isProRes && self != .hevcAlpha }
    /// Codecs that carry a transparency channel (for background removal → transparent).
    var supportsAlpha: Bool { self == .hevcAlpha || self == .proRes4444 }
}

// MARK: Background removal

nonisolated enum BackgroundMode: String, CaseIterable, Codable, Sendable {
    case off, blur, color, image, transparent
    var label: String {
        switch self {
        case .off: "Off"
        case .blur: "Blur"
        case .color: "Color"
        case .image: "Image"
        case .transparent: "Transparent"
        }
    }
}

nonisolated enum SegmentationQuality: String, CaseIterable, Codable, Sendable {
    case fast, balanced, accurate
    var label: String { rawValue.capitalized }
}

nonisolated struct RGBColor: Codable, Hashable, Sendable {
    var r: Double, g: Double, b: Double
    static let chromaGreen = RGBColor(r: 0, g: 0.69, b: 0.25)
    static let presets: [(String, RGBColor)] = [
        ("Green", .chromaGreen), ("Blue", RGBColor(r: 0, g: 0.28, b: 0.73)),
        ("Black", RGBColor(r: 0, g: 0, b: 0)), ("White", RGBColor(r: 1, g: 1, b: 1)),
        ("Gray", RGBColor(r: 0.5, g: 0.5, b: 0.52)),
    ]
}

// MARK: Camera features (iOS camera features macOS exposes, mostly via Continuity Camera)

nonisolated enum FlashSetting: String, CaseIterable, Codable, Sendable {
    case off, auto, on
    var label: String { rawValue.capitalized }
    var avMode: AVCaptureDevice.FlashMode { self == .off ? .off : self == .on ? .on : .auto }
}

nonisolated enum PhotoQuality: String, CaseIterable, Codable, Sendable {
    case speed, balanced, quality
    var label: String { rawValue.capitalized }
    var avValue: AVCapturePhotoOutput.QualityPrioritization {
        switch self {
        case .speed: .speed
        case .balanced: .balanced
        case .quality: .quality
        }
    }
}

nonisolated enum ColorSpaceSetting: String, CaseIterable, Codable, Sendable {
    case sRGB, p3
    var label: String { self == .sRGB ? "sRGB" : "Display P3" }
    var avValue: AVCaptureColorSpace { self == .sRGB ? .sRGB : .P3_D65 }
}

nonisolated enum VideoContainer: String, CaseIterable, Codable, Sendable {
    case mov, mp4
    var label: String { rawValue.uppercased() }
}

nonisolated enum BitratePreset: String, CaseIterable, Codable, Sendable {
    case auto, low, standard, high, max
    var label: String { rawValue.capitalized }
}

nonisolated enum AudioChannels: String, CaseIterable, Codable, Sendable {
    case auto, mono, stereo
    var label: String { rawValue.capitalized }
}

nonisolated enum AudioFormat: String, CaseIterable, Codable, Sendable {
    case aac, pcm
    var label: String { self == .aac ? "AAC" : "PCM 24-bit" }
}

nonisolated enum PhotoFormat: String, CaseIterable, Codable, Sendable {
    case heic, jpeg, png
    var label: String { self == .heic ? "HEIF" : rawValue.uppercased() }
    var fileExtension: String { self == .jpeg ? "jpg" : rawValue }
}

nonisolated enum TimerDelay: Int, CaseIterable, Codable, Sendable {
    case off = 0, three = 3, ten = 10
    var label: String { self == .off ? "Off" : "\(rawValue)s" }
}

nonisolated enum SaveDestination: String, CaseIterable, Codable, Sendable {
    case folder, photos
    var label: String { self == .folder ? "Folder" : "Photos library" }
}

/// Picks the average bitrate (bits per second) handed to the hardware H.264/HEVC encoder.
/// Return `nil` to let the encoder choose its own default.
nonisolated func targetBitrate(width: Int32, height: Int32, fps: Double,
                               codec: VideoCodec, preset: BitratePreset) -> Int? {
    // Bits-per-pixel ladder (H.264 reference). HEVC needs ~60% for the same quality.
    // Frame rate scales by sqrt: at higher fps consecutive frames are more alike.
    let bitsPerPixel: Double
    switch preset {
    case .auto: return nil
    case .low: bitsPerPixel = 0.08
    case .standard: bitsPerPixel = 0.15
    case .high: bitsPerPixel = 0.25
    case .max: bitsPerPixel = 0.40
    }
    let codecFactor = codec == .hevc ? 0.6 : 1.0
    let effectiveFPS = 30 * (max(fps, 1) / 30).squareRoot()
    let bits = Double(width) * Double(height) * effectiveFPS * bitsPerPixel * codecFactor
    return Int(min(max(bits, 1_000_000), 400_000_000))   // 1080p30 H.264 Standard ≈ 9.3 Mbps
}

nonisolated struct Preferences: Codable, Equatable, Sendable {
    var mode: CaptureMode = .photo
    var videoDeviceID: String?
    var audioDeviceID: String?
    var resolution: Dims?
    var fps: Double = 30
    var codec: VideoCodec = .hevc
    var container: VideoContainer = .mov
    var bitrate: BitratePreset = .auto
    var channels: AudioChannels = .auto
    var audioFormat: AudioFormat = .aac
    var inputLevel: Float = 1
    var photoFormat: PhotoFormat = .heic
    var timer: TimerDelay = .off
    var screenFlash = false
    var destination: SaveDestination = .folder
    var photoFolder: URL = Preferences.defaultFolder(.picturesDirectory)
    var videoFolder: URL = Preferences.defaultFolder(.moviesDirectory)
    var pauseWhenHidden = true

    // Image pipeline
    var look: Look = .original
    var lutPath: URL?
    var exposure: Float = 0
    var temperature: Float = 0
    var tint: Float = 0
    var zoom: Double = 1

    // Custom output (video modes): GPU crop + scale to any size, crop centre 0…1
    var customOutput: Dims?
    var cropX: Double = 0.5
    var cropY: Double = 0.5

    // Background removal
    var background: BackgroundMode = .off
    var backgroundColor: RGBColor = .chromaGreen
    var backgroundImagePath: URL?
    var backgroundBlur: Double = 24
    var segmentationQuality: SegmentationQuality = .balanced

    // Camera features
    var flash: FlashSetting = .off
    var photoQuality: PhotoQuality = .balanced
    var responsiveCapture = true
    var torchLevel: Float = 0
    var colorSpace: ColorSpaceSetting = .sRGB
    var autoFrameRate = false
    var cinematic = false
    var cinematicAperture: Float = 2.8

    // Monitoring
    var grid = false
    var safeAreas = false
    var aspectGuide: AspectGuide = .off
    var histogram = false
    var zebras = false
    var zebraLevel: Float = 0.95
    var peaking = false
    var mirrorPreview = true

    // Modes
    var photoAspect: PhotoAspect = .native
    var timeLapseInterval: TimeLapseInterval = .auto
    var slowMoFPS: Double = 120

    // Screen recording
    var screenWindowMode = false
    var screenDisplayID: UInt32?
    var screenWindowID: UInt32?
    var screenCameraBubble = true
    var bubbleSize: BubbleSize = .medium
    var bubbleShape: BubbleShape = .circle
    var screenSystemAudio = true
    var screenMicrophone = true
    var screenShowsCursor = true
    var screenFPS = 30
    var screenCodec: VideoCodec = .hevc
    var hideLensWhileScreenRecording = true

    // Appearance (Settings › Appearance)
    var appearance: AppAppearance = .classic

    // Performance notes the user chose not to see again
    var mutedCostNotes: [String] = []

    // App presence
    var showMenuBarIcon = true
    var hideDockIcon = false
    var globalHotkeys = true

    static func defaultFolder(_ dir: FileManager.SearchPathDirectory) -> URL {
        FileManager.default.urls(for: dir, in: .userDomainMask)[0].appendingPathComponent("Lens", isDirectory: true)
    }

    private static let key = "preferences.v1"

    /// Stored values are merged over the defaults, so adding a setting never resets the others.
    static func load(from defaults: UserDefaults = .standard) -> Preferences {
        guard let data = defaults.data(forKey: key),
              let stored = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let defaultsData = try? JSONEncoder().encode(Preferences()),
              let defaults = try? JSONSerialization.jsonObject(with: defaultsData) as? [String: Any],
              let merged = try? JSONSerialization.data(withJSONObject: defaults.merging(stored) { _, new in new }),
              let prefs = try? JSONDecoder().decode(Preferences.self, from: merged) else { return Preferences() }
        return prefs
    }

    func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }
}

nonisolated enum LensError: LocalizedError {
    case cannotUse(String), photoFailed, exportFailed, photosDenied
    case lutUnsupported, lutInvalid, nothingRecorded, noHighFrameRate
    case noDisplay, screenPermission, noAlphaCodec, backgroundImage

    var errorDescription: String? {
        switch self {
        case .noDisplay: "No display is available to record."
        case .screenPermission: "Lens needs Screen & System Audio Recording permission (System Settings › Privacy & Security). Turn it on, then quit and reopen Lens."
        case .noAlphaCodec: "Transparent backgrounds need HEVC + Alpha or ProRes 4444, and this Mac has neither encoder."
        case .backgroundImage: "That image couldn’t be opened."
        case .lutUnsupported: "Only 3D .cube LUTs are supported (this file is a 1D LUT)."
        case .lutInvalid: "That .cube file couldn’t be read."
        case .nothingRecorded: "Nothing was recorded. The camera sent no frames."
        case .noHighFrameRate: "This camera can’t go above 30 fps, so Slo-mo isn’t available. Try an iPhone (Continuity Camera) or a high-frame-rate webcam."
        case .cannotUse(let name): "Can’t use “\(name)” right now. Another app may be using it."
        case .photoFailed: "The photo couldn’t be captured."
        case .exportFailed: "The MP4 conversion failed. The original MOV was kept."
        case .photosDenied: "Lens isn’t allowed to add to Photos. Check System Settings › Privacy & Security › Photos."
        }
    }
}
