import AppKit
import AVFoundation
import Carbon.HIToolbox
import Observation
import SwiftUI

struct FocusIndicator: Equatable {
    var point: CGPoint      // view coordinates
    var locked: Bool
    var id = UUID()
}

@Observable
final class CameraModel {
    @ObservationIgnored let engine = CaptureEngine()

    var prefs = Preferences.load() {
        didSet {
            guard prefs != oldValue else { return }
            prefs.save()
            prefsDidChange(from: oldValue)
        }
    }

    // Devices & formats
    var cameras: [DeviceInfo] = []
    var microphones: [DeviceInfo] = []
    var resolutions: [Dims] = []
    var frameRates: [Double] = []
    var slowMoRates: [Double] = []
    @ObservationIgnored var slowMoSizes: [Double: Dims] = [:]
    var codecs: [VideoCodec] = VideoCodec.allCases
    var activeDims: Dims?
    var capabilities = DeviceCapabilities()

    // Capture state
    var isRecording = false
    var recordingStart: Date?
    var countdown: Int?
    var isFlashing = false
    var isBlinking = false
    var burstCount = 0
    var thumbnail: NSImage?
    var lastSaved: URL?
    var lastWasAudio = false
    var message: String?
    var accessDenied: String?
    var showOptions = false

    // Pipeline & monitoring state
    var lutName: String?
    var histogramBins: [Float] = []
    var focusIndicator: FocusIndicator?
    var isAEAFLocked = false
    var isWhiteBalanceLocked = false
    var centerStageEnabled = false

    // Custom format, features, background
    var showCustomFormat = false
    var showFeatures = false
    var backgroundImageName: String?
    @ObservationIgnored private var backgroundImage: CIImage?
    /// The rate the sensor actually runs at. Differs from prefs.fps when a custom rate is decimated.
    @ObservationIgnored private(set) var sensorFPS: Double = 30

    // Screen recording
    @ObservationIgnored let screen = ScreenRecorder()
    @ObservationIgnored private let bubble = CameraBubble()
    var isScreenRecording = false

    // Gallery
    var galleryRevision = 0
    var gallerySelection: URL?
    @ObservationIgnored var openWindowAction: OpenWindowAction?

    @ObservationIgnored private var lut: CubeLUT?
    @ObservationIgnored private var started = false
    @ObservationIgnored private var sessionPaused = false
    @ObservationIgnored private var lastConfig: EngineConfiguration?
    @ObservationIgnored private var recordingThroughWriter = false
    @ObservationIgnored private var countdownTask: Task<Void, Never>?
    @ObservationIgnored private var burstTask: Task<Void, Never>?
    @ObservationIgnored private var burstActive = false
    @ObservationIgnored private weak var window: NSWindow?
    @ObservationIgnored private var occlusionTask: Task<Void, Never>?

    var mode: CaptureMode { prefs.mode }

    /// The look every window reads from the environment (Settings › Appearance).
    var theme: LensTheme { LensTheme(appearance: prefs.appearance) }

    // MARK: Derived configuration

    var cameraActive: Bool { mode != .audio && (mode != .screen || prefs.screenCameraBubble) }
    var usesMicrophone: Bool { mode == .video || mode == .audio }

    var pipeline: ImagePipeline {
        ImagePipeline(look: prefs.look, lut: lut, exposure: prefs.exposure,
                      temperature: prefs.temperature, tint: prefs.tint,
                      zoom: cameraActive ? CGFloat(prefs.zoom) : 1,
                      output: mode.isVideo ? prefs.customOutput : nil,
                      cropCenter: CGPoint(x: prefs.cropX, y: prefs.cropY),
                      background: backgroundSpec)
    }

    var backgroundSpec: BackgroundSpec? {
        guard cameraActive, mode != .screen, prefs.background != .off else { return nil }
        let c = prefs.backgroundColor
        return BackgroundSpec(mode: prefs.background, color: CIColor(red: c.r, green: c.g, blue: c.b),
                              image: backgroundImage, blur: prefs.backgroundBlur, quality: prefs.segmentationQuality)
    }

    /// A custom frame rate the camera can't run natively: the recorder drops frames to hit it exactly.
    var needsDecimation: Bool { mode == .video && abs(sensorFPS - prefs.fps) > 0.01 }

    /// Video goes through AVAssetWriter (GPU-processed or retimed) instead of the movie file output.
    var videoUsesWriter: Bool { mode == .video && (pipeline.altersImage || needsDecimation) }

    /// Size the viewfinder overlays should frame: the custom output if set, else the sensor format.
    var displayDims: Dims? { (mode.isVideo ? prefs.customOutput : nil) ?? activeDims }

    private var featureSettings: FeatureSettings {
        FeatureSettings(colorSpace: prefs.colorSpace, autoFrameRate: prefs.autoFrameRate, cinematic: prefs.cinematic,
                        cinematicAperture: prefs.cinematicAperture, responsiveCapture: prefs.responsiveCapture)
    }

    var monitor: MonitorOptions {
        MonitorOptions(zebras: prefs.zebras, zebraLevel: prefs.zebraLevel, peaking: prefs.peaking,
                       histogram: prefs.histogram, mirror: prefs.mirrorPreview)
    }

    /// The Metal viewfinder replaces the zero-cost preview layer only when frames must be altered.
    var usesProcessedPreview: Bool {
        cameraActive && mode != .screen && (pipeline.altersImage || prefs.zebras || prefs.peaking)
    }

    /// Whether raw frames must reach the app at all. When false, the data output is detached.
    var needsVideoData: Bool {
        cameraActive && mode != .screen
            && (usesProcessedPreview || prefs.histogram || mode == .timeLapse || mode == .slowMo
                || virtualCameraFeedsFrames || videoUsesWriter)
    }

    /// True while Lens streams its processed output to the "Lens Camera" virtual camera.
    var virtualCameraFeedsFrames: Bool { virtualCamera.isSending }

    @ObservationIgnored let virtualCamera = VirtualCamera()

    func setVirtualCamera(_ on: Bool) {
        if on {
            guard virtualCamera.startSending() else {
                virtualCamera.refreshStatus()
                show("Install Lens Camera first: Settings › Virtual Camera.")
                return
            }
            engine.processor.setSink(virtualCamera.sink)
            noteCost(.virtualCamera)
        } else {
            engine.processor.setSink(nil)
            virtualCamera.stopSending()
        }
        reconcileSession()
        updateRunningState()
    }

    private var saveTarget: SaveTarget {
        SaveTarget(destination: prefs.destination, photoFolder: prefs.photoFolder, videoFolder: prefs.videoFolder)
    }

    // MARK: Startup

    /// True when the unit-test bundle hosts the app: no camera, hotkeys or windows side effects.
    static let isRunningTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        || NSClassFromString("XCTestCase") != nil

    func start() async {
        guard !started, !Self.isRunningTests else { return }
        started = true
        Log.app.info("Lens starting (\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?", privacy: .public))")
        applyAppPresence()
        virtualCamera.refreshStatus()
        loadBackgroundImage()
        guard await AVCaptureDevice.requestAccess(for: .video) else {
            Log.app.error("Camera access denied")
            accessDenied = "Lens needs camera access. Turn it on in System Settings › Privacy & Security › Camera."
            return
        }
        engine.processor.onHistogram = { bins in
            Task { @MainActor in self.histogramBins = bins }
        }
        AVCaptureDevice.centerStageControlMode = .cooperative
        loadLUT()
        await refreshDevices()
        observeDevices()
        await reconfigure()
        engine.start()
        runSelfTestIfRequested()
    }

    /// Automation hook for testing on real hardware without UI scripting:
    ///   open Lens.app --args -LensSelfTest photo -LensSelfTestCount 3
    /// Takes N photos (2 s apart) after the camera starts, logging each result.
    private func runSelfTestIfRequested() {
        guard let test = UserDefaults.standard.string(forKey: "LensSelfTest") else { return }
        let count = max(1, UserDefaults.standard.integer(forKey: "LensSelfTestCount"))
        Log.app.notice("Self-test '\(test, privacy: .public)' × \(count)")
        selfTestActive = true      // keep the camera running even if the window is covered
        Task {
            // -LensSelfTestCamera iPhone|builtIn|deskView picks a camera of that kind.
            if let kindName = UserDefaults.standard.string(forKey: "LensSelfTestCamera"),
               let camera = cameras.first(where: { String(describing: $0.kind).lowercased() == kindName.lowercased() }) {
                prefs.videoDeviceID = camera.id
                Log.app.notice("Self-test camera: \(camera.name, privacy: .private)")
            }
            if mode != .photo { prefs.mode = .photo }
            await reconfigure()
            sessionPaused = false
            engine.start()
            try? await Task.sleep(for: .seconds(4))
            for i in 1...count {
                if test == "photo" {
                    if mode != .photo { prefs.mode = .photo; await reconfigure() }
                    await capturePhoto(flash: false)
                    Log.app.notice("Self-test photo \(i) done")
                }
                try? await Task.sleep(for: .seconds(2))
            }
            selfTestActive = false
            Log.app.notice("Self-test finished")
        }
    }

    /// Discovery runs off the main thread: the first CoreMediaIO call validates every camera
    /// plug-in's code signature, which macOS flags as UI-blocking work on the main thread.
    private func refreshDevices() async {
        let (cams, mics) = await Task.detached(priority: .userInitiated) {
            (DeviceCatalog.cameras().map(DeviceInfo.init), DeviceCatalog.microphones().map(DeviceInfo.init))
        }.value
        cameras = cams
        microphones = mics
        // Device names often contain the owner's name ("Alex's iPhone"), so they are logged as private.
        Log.device.info("Cameras: \(cams.map { $0.kind.title }.joined(separator: "; "), privacy: .public) names: \(cams.map(\.name).joined(separator: "; "), privacy: .private) | mics: \(mics.count)")
        if !cameras.contains(where: { $0.id == prefs.videoDeviceID }) {
            // systemPreferredCamera respects Continuity Camera's automatic hand-off.
            let preferred = AVCaptureDevice.systemPreferredCamera?.uniqueID
            prefs.videoDeviceID = cameras.contains { $0.id == preferred } ? preferred : cameras.first?.id
        }
        if !microphones.contains(where: { $0.id == prefs.audioDeviceID }) {
            prefs.audioDeviceID = AVCaptureDevice.default(for: .audio)?.uniqueID ?? microphones.first?.id
        }
        updateFormats()
    }

    private func updateFormats() {
        guard let id = prefs.videoDeviceID, let device = AVCaptureDevice(uniqueID: id) else {
            resolutions = []; frameRates = []; slowMoRates = []; slowMoSizes = [:]; return
        }
        resolutions = DeviceCatalog.resolutions(of: device)
        if prefs.resolution.map({ !resolutions.contains($0) }) ?? true {
            prefs.resolution = resolutions.first { $0.height == 1080 } ?? resolutions.first   // iOS default: HD
        }
        let nativeRates = prefs.resolution.map { DeviceCatalog.frameRates(of: device, size: $0) } ?? []
        let maxRate = nativeRates.last ?? 30
        // Any rate from 1 fps up to the camera's maximum is allowed (custom rates included).
        if prefs.fps < 1 || prefs.fps > maxRate + 0.01 {
            prefs.fps = nativeRates.contains(30) ? 30 : maxRate
        }
        frameRates = nativeRates.contains(prefs.fps) ? nativeRates : (nativeRates + [prefs.fps]).sorted()
        // Run the sensor at the custom rate if some format supports it exactly; else the next rate up.
        let native = device.formats.contains {
            DeviceCatalog.dims(of: $0) == prefs.resolution && DeviceCatalog.range(in: $0, for: prefs.fps) != nil
        }
        sensorFPS = native ? prefs.fps : (nativeRates.first { $0 >= prefs.fps } ?? maxRate)
        let slow = DeviceCatalog.slowMotionOptions(of: device)
        slowMoRates = slow.map(\.rate)
        slowMoSizes = Dictionary(uniqueKeysWithValues: slow.map { ($0.rate, $0.size) })
        if !slowMoRates.isEmpty, !slowMoRates.contains(prefs.slowMoFPS) {
            prefs.slowMoFPS = slowMoRates.contains(120) ? 120 : slowMoRates.last!
        }
    }

    /// Resolution and frame rate the camera should run at for the current mode.
    private func captureFormat() -> (Dims?, Double) {
        switch mode {
        case .photo, .audio:
            return (nil, 30)
        case .video:
            return (prefs.resolution, sensorFPS)
        case .timeLapse:
            // A time-lapse keeps ~1 frame in 15+, so run the sensor slowly to save power.
            return (prefs.resolution, frameRates.first { $0 >= 15 } ?? prefs.fps)
        case .slowMo:
            if let size = slowMoSizes[prefs.slowMoFPS] { return (size, prefs.slowMoFPS) }
            return (prefs.resolution, prefs.fps)
        case .screen:
            return (prefs.resolution, frameRates.contains(30) ? 30 : prefs.fps)
        }
    }

    private func observeDevices() {
        for name in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification] {
            Task { [weak self] in
                for await _ in NotificationCenter.default.notifications(named: name) {
                    guard let self else { return }
                    let before = (self.prefs.videoDeviceID, self.prefs.audioDeviceID)
                    await self.refreshDevices()
                    if before != (self.prefs.videoDeviceID, self.prefs.audioDeviceID) { await self.reconfigure() }
                }
            }
        }
    }

    func reconfigure() async {
        guard !isRecording, accessDenied == nil else { return }
        var micAllowed = true
        if usesMicrophone {
            micAllowed = await AVCaptureDevice.requestAccess(for: .audio)
            if !micAllowed { show("Microphone access is off, so recordings will be silent.") }
        }
        updateFormats()
        let (dims, fps) = captureFormat()
        let config = EngineConfiguration(
            mode: mode,
            videoDeviceID: prefs.videoDeviceID,
            audioDeviceID: prefs.audioDeviceID,
            dims: dims,
            fps: fps,
            useCamera: cameraActive,
            useMicrophone: usesMicrophone && micAllowed,
            videoData: needsVideoData,
            audioData: videoUsesWriter && micAllowed,
            features: featureSettings)
        lastConfig = config
        pushPipeline()
        do { activeDims = try await engine.apply(config) } catch { show(error) }
        if prefs.torchLevel > 0 { engine.setTorch(level: prefs.torchLevel) }
        capabilities = await engine.capabilities()
        centerStageEnabled = AVCaptureDevice.isCenterStageEnabled
        isAEAFLocked = false
        isWhiteBalanceLocked = false
        if mode.isVideo {
            codecs = engine.availableCodecs()
            if !codecs.contains(prefs.codec) { prefs.codec = codecs.contains(.hevc) ? .hevc : .h264 }
        }
        engine.setInputLevel(prefs.inputLevel)
        if mode == .screen { await screen.refresh() }
    }

    /// Reconfigures the session only if the set of attached outputs must change.
    private func reconcileSession() {
        guard started, !isRecording, let last = lastConfig else { return }
        let micAllowed = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        let wantsAudioData = videoUsesWriter && micAllowed
        if last.videoData != needsVideoData || last.audioData != wantsAudioData || last.features != featureSettings {
            Task { await reconfigure() }
        }
    }

    private func prefsDidChange(from old: Preferences) {
        noteCostChanges(from: old)
        if prefs.background != old.background {
            Log.pipeline.info("Background → \(self.prefs.background.rawValue, privacy: .public)")
        }
        if prefs.customOutput != old.customOutput || prefs.fps != old.fps {
            Log.pipeline.info("Output → \(self.prefs.customOutput?.detail ?? "native", privacy: .public) @ \(self.prefs.fps, format: .fixed(precision: 3)) fps")
        }
        if prefs.lutPath != old.lutPath { loadLUT() }
        if prefs.backgroundImagePath != old.backgroundImagePath { loadBackgroundImage() }
        if prefs.torchLevel != old.torchLevel { engine.setTorch(level: prefs.torchLevel) }
        if prefs.screenCameraBubble != old.screenCameraBubble, mode == .screen, !isRecording {
            Task { await reconfigure() }
        }
        if prefs.hideDockIcon != old.hideDockIcon || prefs.globalHotkeys != old.globalHotkeys { applyAppPresence() }
        pushPipeline()
        reconcileSession()
    }

    // MARK: App presence: Dock icon, global shortcuts, window

    func applyAppPresence() {
        NSApp.setActivationPolicy(prefs.hideDockIcon ? .accessory : .regular)
        if prefs.globalHotkeys {
            HotKeys.shared.register([
                .init(id: 1, keyCode: kVK_ANSI_R, title: "Start/stop video") { [weak self] in self?.toggleRecordingAnywhere() },
                .init(id: 2, keyCode: kVK_ANSI_P, title: "Take photo") { [weak self] in self?.takePhotoAnywhere() },
                .init(id: 3, keyCode: kVK_ANSI_L, title: "Show/hide Lens") { [weak self] in self?.toggleMainWindow() },
            ] + extraHotKeys())
        } else {
            HotKeys.shared.unregisterAll()
        }
    }

    private func extraHotKeys() -> [HotKeys.Binding] {
        [.init(id: 4, keyCode: kVK_ANSI_S, title: "Start/stop screen recording") { [weak self] in
            self?.toggleScreenRecordingAnywhere()
        }]
    }

    func toggleScreenRecordingAnywhere() {
        Task {
            if isScreenRecording { stopScreenRecording(); return }
            guard !isRecording else { return }
            if mode != .screen { prefs.mode = .screen; await reconfigure() }
            await startScreenRecording()
        }
    }

    // MARK: Screen recording

    func startScreenRecording() async {
        guard !isRecording else { return }
        if prefs.screenMicrophone, !(await AVCaptureDevice.requestAccess(for: .audio)) {
            show("Microphone access is off, so the screen recording will have no mic audio.")
        }
        await screen.refresh()
        guard !screen.permissionDenied else { show(LensError.screenPermission); return }

        let start = Date()
        let windowArea = prefs.screenWindowMode ? prefs.screenWindowID.flatMap { screen.cocoaFrame(ofWindow: $0) } : nil
        if prefs.screenCameraBubble {
            bubble.show(session: engine.session, size: prefs.bubbleSize, shape: prefs.bubbleShape,
                        mirrored: prefs.mirrorPreview, inside: windowArea, start: start) { [weak self] in
                self?.stopScreenRecording()
            }
            try? await Task.sleep(for: .milliseconds(300))   // let the window server list the bubble
        }
        // Only hide Lens if there is still a way to stop: menu bar, shortcut, or the bubble's stop button.
        let canStopElsewhere = prefs.showMenuBarIcon || prefs.globalHotkeys || prefs.screenCameraBubble
        let lensWindowID = window.map { CGWindowID($0.windowNumber) }
        if prefs.hideLensWhileScreenRecording, canStopElsewhere { window?.orderOut(nil) }

        let mp4 = prefs.container == .mp4
        let url = MediaSaver.tempURL(ext: mp4 ? "mp4" : "mov")
        let micAllowed = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        let config = ScreenRecordingConfig(
            displayID: prefs.screenDisplayID,
            windowID: prefs.screenWindowMode ? prefs.screenWindowID : nil,
            fps: prefs.screenFPS,
            showsCursor: prefs.screenShowsCursor,
            systemAudio: prefs.screenSystemAudio,
            microphoneID: prefs.screenMicrophone && micAllowed ? prefs.audioDeviceID : nil,
            codec: prefs.screenCodec,
            fileType: mp4 ? .mp4 : .mov)

        isRecording = true
        isScreenRecording = true
        recordingStart = start
        let target = saveTarget
        do {
            try await screen.start(config, bubbleWindowID: bubble.windowID, lensWindowID: lensWindowID, to: url) { file, error in
                self.screenRecordingFinished(file: file, error: error, target: target)
            }
        } catch {
            isRecording = false
            isScreenRecording = false
            recordingStart = nil
            bubble.hide()
            showMainWindow()
            show(error)
        }
    }

    func stopScreenRecording() {
        Task { await screen.stop() }
    }

    private func screenRecordingFinished(file: URL, error: Error?, target: SaveTarget) {
        isRecording = false
        isScreenRecording = false
        recordingStart = nil
        bubble.hide()
        showMainWindow()
        if let error { show(error) }
        Task.detached(priority: .utility) {
            guard FileManager.default.fileExists(atPath: file.path) else { return }
            let thumb = await Thumbnailer.movieFrame(at: file)
            do {
                let saved = try await MediaSaver.store(file, kind: .video, target: target)
                await self.didSave(saved, thumb: thumb, audio: false)
            } catch {
                await self.show(error)
            }
        }
    }

    var statusLine: String {
        if isRecording { return "● Recording \(mode.title.capitalized)" }
        return "Lens — \(mode.title.capitalized)"
    }

    func showMainWindow() {
        if let window {
            window.makeKeyAndOrderFront(nil)
        } else {
            openWindowAction?(id: "camera")
        }
        NSApp.activate()
    }

    func toggleMainWindow() {
        if let window, window.isVisible, NSApp.isActive { window.orderOut(nil) } else { showMainWindow() }
    }

    /// From the menu bar or a global shortcut: switch mode if needed, then fire.
    func takePhotoAnywhere() {
        Task {
            if mode != .photo, !isRecording { prefs.mode = .photo; await reconfigure() }
            if mode == .photo { shutterPressed() }
        }
    }

    func toggleRecordingAnywhere() {
        if isScreenRecording { stopScreenRecording(); return }
        Task {
            if !mode.records, !isRecording { prefs.mode = .video; await reconfigure() }
            if mode.records { shutterPressed() }
        }
    }

    private func pushPipeline() {
        engine.processor.update(pipeline: pipeline, monitor: monitor)
    }

    private func loadLUT() {
        guard let url = prefs.lutPath else { lut = nil; lutName = nil; return }
        do {
            let loaded = try CubeLUT(url: url)
            lut = loaded
            lutName = loaded.name
        } catch {
            lut = nil
            lutName = nil
            show(error)
            prefs.lutPath = nil
        }
    }

    /// Decoded once at ≤ 2560 px into memory: per-frame compositing never touches the file again.
    private func loadBackgroundImage() {
        guard let url = prefs.backgroundImagePath else { backgroundImage = nil; backgroundImageName = nil; return }
        guard let cg = Thumbnailer.image(at: url, maxPixel: 2560) else {
            show(LensError.backgroundImage)
            prefs.backgroundImagePath = nil
            return
        }
        backgroundImage = CIImage(cgImage: cg)
        backgroundImageName = url.deletingPathExtension().lastPathComponent
        pushPipeline()
    }

    func chooseBackgroundImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.message = "Choose a background image"
        if panel.runModal() == .OK, let url = panel.url {
            prefs.backgroundImagePath = url
            prefs.background = .image
        }
    }

    // MARK: Custom output size & frame rate

    func setCustomOutput(_ dims: Dims?) {
        guard !isRecording else { return }
        prefs.customOutput = dims.map { Dims(width: max(16, $0.width & ~1), height: max(16, $0.height & ~1)) }
    }

    func setCustomFrameRate(_ fps: Double) {
        guard !isRecording, fps >= 1 else { return }
        prefs.fps = (fps * 1000).rounded() / 1000
        Task {
            await reconfigure()
            if needsDecimation { noteCost(.customFrameRate) }
        }
    }

    var maxFrameRate: Double {
        guard let id = prefs.videoDeviceID, let device = AVCaptureDevice(uniqueID: id), let size = prefs.resolution else { return 30 }
        return DeviceCatalog.frameRates(of: device, size: size).last ?? 30
    }

    // MARK: Camera features

    func performReaction(_ raw: String) { engine.performReaction(raw) }

    // MARK: Performance notes

    /// The note currently popped up (one at a time).
    var costNote: CostNote?
    @ObservationIgnored private var costNotesShown: Set<CostNote> = []

    /// Pops up a note the first time per session a costly feature is turned on, unless muted.
    func noteCost(_ note: CostNote) {
        guard !Self.isRunningTests, !prefs.mutedCostNotes.contains(note.rawValue),
              costNotesShown.insert(note).inserted else { return }
        Log.app.info("Cost note: \(note.rawValue, privacy: .public)")
        costNote = note
        Task {
            try? await Task.sleep(for: .seconds(14))
            if costNote == note { costNote = nil }
        }
    }

    func dismissCostNote(mute: Bool) {
        if mute, let note = costNote, !prefs.mutedCostNotes.contains(note.rawValue) {
            prefs.mutedCostNotes.append(note.rawValue)
        }
        costNote = nil
    }

    /// Detects off→on transitions of costly settings.
    private func noteCostChanges(from old: Preferences) {
        func imageWork(_ p: Preferences) -> Bool {
            p.look != .original || p.lutPath != nil || p.exposure != 0 || p.temperature != 0 || p.tint != 0
                || p.zoom > 1.001 || p.customOutput != nil
        }
        if old.background == .off, prefs.background != .off { noteCost(.backgroundRemoval) }
        else if !imageWork(old), imageWork(prefs) { noteCost(.imageProcessing) }
        if !old.histogram, prefs.histogram { noteCost(.histogram) }
        if (!old.zebras && prefs.zebras) || (!old.peaking && prefs.peaking) { noteCost(.monitoring) }
        if old.mode != prefs.mode, prefs.mode == .timeLapse || prefs.mode == .slowMo { noteCost(.retimedRecording) }
    }

    // MARK: Flash: the iPhone's LED flash over Continuity Camera, otherwise the screen flash

    /// The camera has a real flash (an iPhone via Continuity Camera).
    var hasRealFlash: Bool { !capabilities.flashModes.isEmpty }

    var flashIsActive: Bool { hasRealFlash ? prefs.flash != .off : prefs.screenFlash }

    var flashSymbol: String {
        guard hasRealFlash else { return prefs.screenFlash ? "bolt.fill" : "bolt.slash.fill" }
        switch prefs.flash {
        case .off: return "bolt.slash.fill"
        case .auto: return "bolt.badge.automatic.fill"
        case .on: return "bolt.fill"
        }
    }

    /// iOS behaviour: Off → Auto → On for a real flash; on/off for the screen flash.
    func cycleFlash() {
        if hasRealFlash {
            let modes = capabilities.flashModes
            let i = modes.firstIndex(of: prefs.flash) ?? -1
            prefs.flash = modes[(i + 1) % modes.count]
            Log.photo.info("iPhone flash → \(self.prefs.flash.rawValue, privacy: .public)")
        } else {
            prefs.screenFlash.toggle()
        }
    }

    func refreshCapabilities() async {
        capabilities = await engine.capabilities()
        centerStageEnabled = AVCaptureDevice.isCenterStageEnabled
    }

    func chooseLUT() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.init(filenameExtension: "cube") ?? .data]
        panel.message = "Choose a 3D .cube LUT"
        if panel.runModal() == .OK { prefs.lutPath = panel.url }
    }

    // MARK: Selection

    func select(mode newMode: CaptureMode) {
        guard !isRecording, newMode != mode, newMode.isAvailable else { return }
        Log.app.info("Mode → \(newMode.rawValue, privacy: .public)")
        cancelCountdown()
        prefs.mode = newMode
        Task { await reconfigure() }
    }

    func stepMode(_ delta: Int) {
        let modes = CaptureMode.allCases.filter(\.isAvailable)
        guard let i = modes.firstIndex(of: mode) else { return }
        let next = i + delta
        if modes.indices.contains(next) { select(mode: modes[next]) }
    }

    func select(camera id: String) {
        guard !isRecording, id != prefs.videoDeviceID else { return }
        prefs.videoDeviceID = id
        Task { await reconfigure() }
    }

    func nextCamera() {
        guard cameras.count > 1, let i = cameras.firstIndex(where: { $0.id == prefs.videoDeviceID }) else { return }
        select(camera: cameras[(i + 1) % cameras.count].id)
    }

    func select(microphone id: String) {
        guard !isRecording, id != prefs.audioDeviceID else { return }
        prefs.audioDeviceID = id
        Task { await reconfigure() }
    }

    func select(resolution: Dims) {
        guard !isRecording else { return }
        prefs.resolution = resolution
        Task { await reconfigure() }
    }

    func select(fps: Double) {
        guard !isRecording else { return }
        if mode == .slowMo { prefs.slowMoFPS = fps } else { prefs.fps = fps }
        Task { await reconfigure() }
    }

    func cycleResolution() {
        guard let current = prefs.resolution, let i = resolutions.firstIndex(of: current), !resolutions.isEmpty else { return }
        select(resolution: resolutions[(i + 1) % resolutions.count])
    }

    func cycleFrameRate() {
        let rates = mode == .slowMo ? slowMoRates : frameRates
        let current = mode == .slowMo ? prefs.slowMoFPS : prefs.fps
        guard let i = rates.firstIndex(of: current), !rates.isEmpty else { return }
        select(fps: rates[(i + 1) % rates.count])
    }

    func cycleCodec() {
        guard let i = codecs.firstIndex(of: prefs.codec), !codecs.isEmpty else { return }
        prefs.codec = codecs[(i + 1) % codecs.count]
    }

    func setInputLevel(_ level: Float) {
        prefs.inputLevel = level
        engine.setInputLevel(level)
    }

    // MARK: Manual controls

    /// Digital zoom on the GPU. Mac cameras have no optical or sensor zoom API.
    func setZoom(_ value: Double) {
        let clamped = min(max(value, 1), 8)
        // A movie-file recording can't change framing mid-take; a writer recording can.
        if isRecording, !recordingThroughWriter { return }
        prefs.zoom = (clamped * 20).rounded() / 20
    }

    /// `videoRect` is where the video is drawn in the view (aspect-fit).
    func focus(at point: CGPoint, in videoRect: CGRect, lock: Bool) {
        guard cameraActive, videoRect.contains(point), capabilities.focusPoint || capabilities.exposurePoint else { return }
        var x = (point.x - videoRect.minX) / videoRect.width
        var y = (point.y - videoRect.minY) / videoRect.height
        if prefs.mirrorPreview { x = 1 - x }
        // A custom output shows only part of the sensor: map back through the crop.
        if mode.isVideo, let out = prefs.customOutput, let sensor = activeDims, sensor.height > 0, out.height > 0 {
            let sensorAspect = CGFloat(sensor.width) / CGFloat(sensor.height)
            let outAspect = CGFloat(out.width) / CGFloat(out.height)
            let rw = outAspect < sensorAspect ? outAspect / sensorAspect : 1
            let rh = outAspect < sensorAspect ? 1 : sensorAspect / outAspect
            x = (1 - rw) * prefs.cropX + x * rw
            y = (1 - rh) * prefs.cropY + y * rh
        }
        let z = CGFloat(prefs.zoom)
        x = 0.5 + (x - 0.5) / z
        y = 0.5 + (y - 0.5) / z
        engine.focusAndExpose(at: CGPoint(x: x, y: y), lock: lock)
        isAEAFLocked = lock
        let indicator = FocusIndicator(point: point, locked: lock)
        focusIndicator = indicator
        if !lock {
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                if focusIndicator?.id == indicator.id { focusIndicator = nil }
            }
        }
    }

    func lockAEAFAtCenter() {
        engine.focusAndExpose(at: CGPoint(x: 0.5, y: 0.5), lock: true)
        isAEAFLocked = true
    }

    func unlockAEAF() {
        guard isAEAFLocked else { return }
        engine.focusAndExpose(at: CGPoint(x: 0.5, y: 0.5), lock: false)
        isAEAFLocked = false
        focusIndicator = nil
    }

    func toggleWhiteBalanceLock() {
        isWhiteBalanceLocked.toggle()
        engine.setWhiteBalanceLocked(isWhiteBalanceLocked)
    }

    func setCenterStage(_ on: Bool) {
        AVCaptureDevice.centerStageControlMode = .cooperative
        AVCaptureDevice.isCenterStageEnabled = on
        centerStageEnabled = AVCaptureDevice.isCenterStageEnabled
    }

    /// The system's own effects (Portrait blur, Studio Light, backgrounds, reactions), run by the system on the Neural Engine.
    func showVideoEffects() { AVCaptureDevice.showSystemUserInterface(.videoEffects) }
    /// Voice Isolation / Wide Spectrum microphone modes.
    func showMicrophoneModes() { AVCaptureDevice.showSystemUserInterface(.microphoneModes) }

    func resetAdjustments() {
        prefs.exposure = 0
        prefs.temperature = 0
        prefs.tint = 0
        prefs.zoom = 1
    }

    // MARK: Shutter

    /// Press and hold in Photo mode fires a burst (the classic iOS behavior).
    func shutterDown() {
        guard mode == .photo, countdownTask == nil else { return }
        burstTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard let self, !Task.isCancelled else { return }
            self.burstActive = true
            self.burstCount = 0
            while !Task.isCancelled {
                await self.capturePhoto(flash: false)
                self.burstCount += 1
            }
        }
    }

    func shutterUp() {
        if mode == .photo {
            let wasBurst = burstActive
            burstTask?.cancel()
            burstTask = nil
            burstActive = false
            burstCount = 0
            if wasBurst { return }
        }
        shutterPressed()
    }

    func shutterPressed() {
        if countdownTask != nil { cancelCountdown(); return }
        switch mode {
        case .photo:
            runAfterTimer { await self.capturePhoto(flash: !self.hasRealFlash && self.prefs.screenFlash) }
        case .screen:
            if isScreenRecording { stopScreenRecording() } else { runAfterTimer { await self.startScreenRecording() } }
        default:
            if isRecording { engine.stopRecording() } else { runAfterTimer { self.startRecording() } }
        }
    }

    private func runAfterTimer(_ action: @escaping () async -> Void) {
        let seconds = prefs.timer.rawValue
        guard seconds > 0 else { Task { await action() }; return }
        countdownTask = Task {
            for s in stride(from: seconds, to: 0, by: -1) {
                countdown = s
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
            }
            countdown = nil
            countdownTask = nil
            await action()
        }
    }

    func cancelCountdown() {
        countdownTask?.cancel()
        countdownTask = nil
        countdown = nil
    }

    // MARK: Photo

    private func capturePhoto(flash: Bool) async {
        if flash {
            isFlashing = true   // A full-window white "Retina Flash" lights the subject.
            try? await Task.sleep(for: .milliseconds(350))
        }
        blink()
        do {
            let realFlash = capabilities.flashModes.isEmpty ? FlashSetting.off : prefs.flash
            let (data, format): (Data, PhotoFormat)
            do {
                (data, format) = try await engine.capturePhoto(format: prefs.photoFormat, flash: realFlash,
                                                               quality: prefs.photoQuality)
            } catch let error as NSError where error.domain == AVFoundationErrorDomain && error.code == -11800 {
                // Transient: the pipeline was rebuilding (e.g. a camera format switch). Retry once.
                Log.photo.notice("Capture hit -11800; retrying once")
                try? await Task.sleep(for: .milliseconds(400))
                (data, format) = try await engine.capturePhoto(format: prefs.photoFormat, flash: realFlash,
                                                               quality: prefs.photoQuality)
            }
            isFlashing = false
            let target = saveTarget
            let pipeline = pipeline
            let aspect = prefs.photoAspect
            Task.detached(priority: .utility) {
                let (final, finalFormat) = PhotoProcessor.process(data, format: format, pipeline: pipeline, aspect: aspect)
                let url = MediaSaver.tempURL(ext: finalFormat.fileExtension)
                do {
                    try final.write(to: url)
                    let thumb = Thumbnailer.image(at: url)
                    let saved = try await MediaSaver.store(url, kind: .photo, target: target)
                    await self.didSave(saved, thumb: thumb, audio: false)
                } catch {
                    await self.show(error)
                }
            }
        } catch {
            isFlashing = false
            show(error)
        }
    }

    private func blink() {
        isBlinking = true
        Task {
            try? await Task.sleep(for: .milliseconds(90))
            isBlinking = false
        }
    }

    // MARK: Recording

    private func startRecording() {
        guard !isRecording else { return }
        if mode == .slowMo, slowMoSizes[prefs.slowMoFPS] == nil { show(LensError.noHighFrameRate); return }

        let kind: MediaKind = mode == .audio ? .audio : .video
        // Transparent background: switch to an alpha-capable codec if the chosen one has no alpha.
        let wantsAlpha = mode.isVideo && backgroundSpec?.transparent == true
        var codec = prefs.codec
        if wantsAlpha, !codec.supportsAlpha {
            if CaptureEngine.encoders[.hevcAlpha] != nil { codec = .hevcAlpha }
            else if CaptureEngine.encoders[.proRes4444] != nil { codec = .proRes4444 }
            else { show(LensError.noAlphaCodec) }
        }
        let alpha = wantsAlpha && codec.supportsAlpha
        let mp4 = prefs.container == .mp4 && codec.supportsMP4
        let fileType: AVFileType = mp4 ? .mp4 : .mov
        let (sensorDims, sensorRate) = captureFormat()
        let dims = (mode.isVideo ? prefs.customOutput : nil) ?? sensorDims
        let fps = mode == .video ? prefs.fps : sensorRate

        let target: RecordingTarget
        switch mode {
        case .audio: target = .audioFile
        case .video: target = videoUsesWriter ? .writer(fileType, .realtime) : .movieFile
        case .timeLapse: target = .writer(fileType, .timeLapse(interval: prefs.timeLapseInterval.seconds))
        case .slowMo: target = .writer(fileType, .slowMotion(factor: fps / 30))
        case .photo, .screen: return
        }

        let ext: String
        switch target {
        case .audioFile: ext = prefs.audioFormat == .pcm ? "wav" : "m4a"
        case .movieFile: ext = "mov"
        case .writer: ext = mp4 ? "mp4" : "mov"
        }
        let url = MediaSaver.tempURL(ext: ext)
        let outputFPS = (mode == .timeLapse || mode == .slowMo) ? 30 : fps
        let options = RecordingOptions(
            codec: codec,
            bitrate: dims.flatMap {
                targetBitrate(width: $0.width, height: $0.height, fps: outputFPS, codec: codec, preset: prefs.bitrate)
            },
            fps: outputFPS,
            channels: prefs.channels,
            audioFormat: prefs.audioFormat,
            frameRateLimit: needsDecimation ? prefs.fps : nil,
            alpha: alpha)
        let wantsRemux: Bool
        if case .movieFile = target { wantsRemux = mp4 } else { wantsRemux = false }
        if case .writer = target { recordingThroughWriter = true } else { recordingThroughWriter = false }
        let saveTarget = saveTarget

        isRecording = true
        recordingStart = .now
        // The model lives for the whole app run, so capturing it strongly is fine here.
        engine.startRecording(to: url, target: target, options: options) { file, error in
            Task { @MainActor in
                self.isRecording = false
                self.recordingStart = nil
                self.recordingThroughWriter = false
                self.updateRunningState()
                self.reconcileSession()
            }
            Task.detached(priority: .utility) {
                if let error { await self.show(error) }
                guard FileManager.default.fileExists(atPath: file.path) else { return }
                var final = file
                if wantsRemux {
                    do { final = try await MediaSaver.remuxToMP4(file) } catch { await self.show(LensError.exportFailed) }
                }
                let thumb = kind == .video ? await Thumbnailer.movieFrame(at: final) : nil
                do {
                    let saved = try await MediaSaver.store(final, kind: kind, target: saveTarget)
                    await self.didSave(saved, thumb: thumb, audio: kind == .audio)
                } catch {
                    await self.show(error)
                }
            }
        }
    }

    // MARK: Results

    private func didSave(_ url: URL?, thumb: CGImage?, audio: Bool) {
        lastSaved = url
        lastWasAudio = audio
        thumbnail = thumb.map { NSImage(cgImage: $0, size: .zero) }
        if let url { gallerySelection = url }
        galleryRevision += 1
    }

    func openLast() {
        if lastSaved != nil || prefs.destination == .folder {
            openWindowAction?(id: "gallery")
            NSApp.activate()
        } else if prefs.destination == .photos, let photos = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Photos") {
            NSWorkspace.shared.openApplication(at: photos, configuration: .init())
        }
    }

    func show(_ error: Error) {
        Log.app.error("\(String(describing: error), privacy: .public)")
        show(error.localizedDescription)
    }

    func show(_ text: String) {
        message = text
        Task {
            try? await Task.sleep(for: .seconds(3))
            if message == text { message = nil }
        }
    }

    // MARK: Energy: stop the camera while the window can't be seen

    func attach(window newWindow: NSWindow?) {
        guard let newWindow, newWindow !== window else { return }
        window = newWindow
        occlusionTask?.cancel()
        occlusionTask = Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: NSWindow.didChangeOcclusionStateNotification,
                                                                    object: newWindow) {
                self?.updateRunningState()
            }
        }
    }

    /// Something other than the main window still needs the camera (e.g. a recording).
    @ObservationIgnored private var selfTestActive = false

    private var cameraNeededWhileHidden: Bool {
        isRecording || countdownTask != nil || virtualCamera.isSending || selfTestActive
    }

    func updateRunningState() {
        guard let window, started, accessDenied == nil else { return }
        if window.occlusionState.contains(.visible) || cameraNeededWhileHidden {
            if sessionPaused { engine.start(); sessionPaused = false }
        } else if prefs.pauseWhenHidden, !sessionPaused {
            engine.stop()
            sessionPaused = true
        }
    }
}
