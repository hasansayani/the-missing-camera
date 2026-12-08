import SwiftUI

/// The iOS "chevron" tray: strips of capsule controls above the shutter.
/// Row 1 is specific to the mode; row 2 holds image and monitoring tools for any camera mode.
struct OptionsTray: View {
    @Environment(CameraModel.self) private var model
    @Environment(\.lensTheme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            ChipRow { modeChips }
            if model.cameraActive, model.mode != .screen {
                Divider().overlay(theme.isGlass ? Lagoon.track : .white.opacity(0.12))
                ChipRow { imageChips }
            }
        }
        .environment(\.insideGlass, true)   // chips: plain fill, the tray itself is the glass
        .themedSurface(Rectangle(), classic: .black.opacity(0.6))
    }

    // MARK: Mode-specific

    @ViewBuilder private var modeChips: some View {
        @Bindable var model = model
        switch model.mode {
        case .photo:
            ChipPicker(title: "Timer", selection: $model.prefs.timer, options: TimerDelay.allCases, label: \.label)
            ChipPicker(title: "Format", selection: $model.prefs.photoFormat, options: PhotoFormat.allCases, label: \.label)
            ChipPicker(title: "Aspect", selection: $model.prefs.photoAspect, options: PhotoAspect.allCases, label: \.label)
            if model.hasRealFlash {
                ChipPicker(title: "iPhone Flash", selection: $model.prefs.flash,
                           options: model.capabilities.flashModes, label: \.label)
            } else {
                ToggleChip(title: "Flash", isOn: $model.prefs.screenFlash, onLabel: "Screen")
            }
        case .video:
            ChipPicker(title: "Timer", selection: $model.prefs.timer, options: TimerDelay.allCases, label: \.label)
            resolutionChip
            Menu {
                ForEach(model.frameRates, id: \.self) { rate in
                    Button { model.select(fps: rate) } label: {
                        if rate == model.prefs.fps { Label(fpsLabel(rate), systemImage: "checkmark") } else { Text(fpsLabel(rate)) }
                    }
                }
                Divider()
                Button("Custom Frame Rate…") { model.showCustomFormat = true }
            } label: {
                ChipLabel(title: "FPS", value: fpsLabel(model.prefs.fps) + (model.needsDecimation ? "*" : ""))
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .help(model.needsDecimation ? "Recorded from \(fpsLabel(model.sensorFPS)) fps, keeping exactly \(fpsLabel(model.prefs.fps))" : "")
            cropChips
            codecChips
            audioChips
        case .timeLapse:
            ChipPicker(title: "Interval", selection: $model.prefs.timeLapseInterval,
                       options: TimeLapseInterval.allCases, label: \.label)
            ChipPicker(title: "Timer", selection: $model.prefs.timer, options: TimerDelay.allCases, label: \.label)
            resolutionChip
            cropChips
            codecChips
        case .slowMo:
            if model.slowMoRates.isEmpty {
                Text("This camera tops out at \(fpsLabel(model.frameRates.last ?? 30)) fps. Slo-mo needs 50 fps or more.")
                    .font(.system(size: 12)).foregroundStyle(theme.isGlass ? Lagoon.textSecondary : .white.opacity(0.8))
            } else {
                ChipPicker(title: "Speed", selection: Binding(get: { model.prefs.slowMoFPS }, set: { model.select(fps: $0) }),
                           options: model.slowMoRates,
                           label: { "\(fpsLabel($0)) fps · \(String(format: "%g", $0 / 30))× slower" })
                ChipPicker(title: "Timer", selection: $model.prefs.timer, options: TimerDelay.allCases, label: \.label)
                codecChips
            }
        case .audio:
            audioChips
        case .screen:
            ChipPicker(title: "Timer", selection: $model.prefs.timer, options: TimerDelay.allCases, label: \.label)
            ChipPicker(title: "Container", selection: $model.prefs.container, options: VideoContainer.allCases, label: \.label)
            ActionChip(title: "Mic Mode", label: "System…") { model.showMicrophoneModes() }
        }
    }

    @ViewBuilder private var resolutionChip: some View {
        Menu {
            Section("Camera format") {
                ForEach(model.resolutions, id: \.self) { size in
                    Button { model.select(resolution: size) } label: {
                        let text = "\(size.label) \(size.detail)"
                        if size == model.prefs.resolution { Label(text, systemImage: "checkmark") } else { Text(text) }
                    }
                }
            }
            Divider()
            Button("Custom Size…") { model.showCustomFormat = true }
            if model.prefs.customOutput != nil {
                Button("Use Camera Size") { model.setCustomOutput(nil) }
            }
        } label: {
            if let custom = model.prefs.customOutput {
                ChipLabel(title: "Output", value: custom.detail, highlighted: true)
            } else {
                ChipLabel(title: "Resolution", value: model.prefs.resolution.map { "\($0.label) \($0.detail)" } ?? "–")
            }
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
    }

    /// Where a custom-size crop sits inside the camera frame.
    @ViewBuilder private var cropChips: some View {
        @Bindable var model = model
        if model.prefs.customOutput != nil {
            SliderChip(title: "Crop ↔", value: Binding(get: { Float(model.prefs.cropX) }, set: { model.prefs.cropX = Double($0) }),
                       range: 0...1, format: { "\(Int($0 * 100))%" }, reset: 0.5)
            SliderChip(title: "Crop ↕", value: Binding(get: { Float(model.prefs.cropY) }, set: { model.prefs.cropY = Double($0) }),
                       range: 0...1, format: { "\(Int($0 * 100))%" }, reset: 0.5)
        }
    }

    /// Background removal (Vision person segmentation), for every camera.
    @ViewBuilder private var backgroundChips: some View {
        @Bindable var model = model
        ChipPicker(title: "Background", selection: $model.prefs.background, options: BackgroundMode.allCases, label: \.label)
        switch model.prefs.background {
        case .blur:
            SliderChip(title: "Blur", value: Binding(get: { Float(model.prefs.backgroundBlur) },
                                                     set: { model.prefs.backgroundBlur = Double($0) }),
                       range: 4...60, format: { "\(Int($0))" }, reset: 24)
        case .color:
            Menu {
                ForEach(RGBColor.presets, id: \.0) { name, color in
                    Button(name) { model.prefs.backgroundColor = color }
                }
            } label: {
                ChipLabel(title: "Color", value: RGBColor.presets.first { $0.1 == model.prefs.backgroundColor }?.0 ?? "Custom")
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            ColorPicker("", selection: Binding(
                get: { Color(red: model.prefs.backgroundColor.r, green: model.prefs.backgroundColor.g, blue: model.prefs.backgroundColor.b) },
                set: { color in
                    if let c = NSColor(color).usingColorSpace(.sRGB) {
                        model.prefs.backgroundColor = RGBColor(r: c.redComponent, g: c.greenComponent, b: c.blueComponent)
                    }
                }), supportsOpacity: false)
                .labelsHidden()
        case .image:
            ActionChip(title: "Image", label: model.backgroundImageName ?? "Choose…") { model.chooseBackgroundImage() }
        case .transparent:
            ChipLabel(title: "Records", value: "Alpha (HEVC/ProRes 4444)")
        case .off:
            EmptyView()
        }
        if model.prefs.background != .off {
            ChipPicker(title: "Edge Quality", selection: $model.prefs.segmentationQuality,
                       options: SegmentationQuality.allCases, label: \.label)
        }
    }

    @ViewBuilder private var codecChips: some View {
        @Bindable var model = model
        ChipPicker(title: "Codec", selection: $model.prefs.codec, options: model.codecs, label: \.label)
        ChipPicker(title: "Container", selection: $model.prefs.container,
                   options: model.prefs.codec.supportsMP4 ? VideoContainer.allCases : [.mov], label: \.label)
        if model.prefs.codec.supportsBitrate {
            ChipPicker(title: "Bitrate", selection: $model.prefs.bitrate, options: BitratePreset.allCases, label: \.label)
        }
    }

    @ViewBuilder private var audioChips: some View {
        @Bindable var model = model
        ChipPicker(title: "Mic",
                   selection: Binding(get: { model.prefs.audioDeviceID ?? "" }, set: { model.select(microphone: $0) }),
                   options: model.microphones.map(\.id),
                   label: { id in model.microphones.first { $0.id == id }?.name ?? "None" })
        ChipPicker(title: "Channels", selection: $model.prefs.channels, options: AudioChannels.allCases, label: \.label)
        ChipPicker(title: "Audio", selection: $model.prefs.audioFormat, options: AudioFormat.allCases, label: \.label)
        SliderChip(title: "Level", value: Binding(get: { model.prefs.inputLevel }, set: { model.setInputLevel($0) }),
                   range: 0...1, format: { "\(Int($0 * 100))%" }, reset: 1)
        ActionChip(title: "Mic Mode", label: "System…") { model.showMicrophoneModes() }
    }

    // MARK: Image & monitoring

    @ViewBuilder private var imageChips: some View {
        @Bindable var model = model
        ActionChip(title: "Camera", label: "Features…") { model.showFeatures = true }
        backgroundChips
        ChipPicker(title: "Look", selection: $model.prefs.look, options: Look.allCases, label: \.label)
        Menu {
            Button("Choose .cube LUT…") { model.chooseLUT() }
            if model.lutName != nil { Button("No LUT") { model.prefs.lutPath = nil } }
        } label: {
            ChipLabel(title: "LUT", value: model.lutName ?? "None", highlighted: model.lutName != nil)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()

        SliderChip(title: "Exposure", value: $model.prefs.exposure, range: -2...2,
                   format: { String(format: "%+.1f EV", $0) }, reset: 0)
        SliderChip(title: "Warmth", value: $model.prefs.temperature, range: -1...1,
                   format: { String(format: "%+.0f", $0 * 100) }, reset: 0)
        SliderChip(title: "Tint", value: $model.prefs.tint, range: -1...1,
                   format: { String(format: "%+.0f", $0 * 100) }, reset: 0)
        SliderChip(title: "Zoom", value: Binding(get: { Float(model.prefs.zoom) }, set: { model.setZoom(Double($0)) }),
                   range: 1...8, format: { String(format: "%.1f×", $0) }, reset: 1)

        if model.capabilities.focusLock || model.capabilities.exposureLock {
            ToggleChip(title: "AE/AF", isOn: Binding(get: { model.isAEAFLocked }, set: { on in
                if on { model.lockAEAFAtCenter() } else { model.unlockAEAF() }
            }), onLabel: "Locked", offLabel: "Auto")
        }
        if model.capabilities.whiteBalanceLock {
            ToggleChip(title: "AWB", isOn: Binding(get: { model.isWhiteBalanceLocked }, set: { _ in model.toggleWhiteBalanceLock() }),
                       onLabel: "Locked", offLabel: "Auto")
        }
        if model.capabilities.centerStage {
            ToggleChip(title: "Center Stage", isOn: Binding(get: { model.centerStageEnabled }, set: { model.setCenterStage($0) }))
        }
        ActionChip(title: "Effects", label: "Portrait…") { model.showVideoEffects() }

        ToggleChip(title: "Grid", isOn: $model.prefs.grid)
        ToggleChip(title: "Safe Areas", isOn: $model.prefs.safeAreas)
        if model.mode != .photo {
            ChipPicker(title: "Frame Guide", selection: $model.prefs.aspectGuide, options: AspectGuide.allCases, label: \.label)
        }
        ToggleChip(title: "Histogram", isOn: $model.prefs.histogram)
        ToggleChip(title: "Zebras", isOn: $model.prefs.zebras)
        if model.prefs.zebras {
            ChipPicker(title: "Zebra Level", selection: $model.prefs.zebraLevel,
                       options: [0.7, 0.8, 0.9, 0.95, 1.0] as [Float], label: { "\(Int($0 * 100))%" })
        }
        ToggleChip(title: "Peaking", isOn: $model.prefs.peaking)
        ToggleChip(title: "Mirror", isOn: $model.prefs.mirrorPreview)
        ToggleChip(title: "Lens Camera", isOn: Binding(get: { model.virtualCamera.isSending },
                                                       set: { model.setVirtualCamera($0) }),
                   onLabel: "Sending", offLabel: "Off")
        ActionChip(title: "Adjustments", label: "Reset") { model.resetAdjustments() }
    }
}

private struct ChipRow<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) { content }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
        }
    }
}

struct ChipLabel: View {
    @Environment(\.lensTheme) private var theme
    let title: String
    let value: String
    var highlighted = false

    var body: some View {
        VStack(spacing: 1) {
            Text(title.uppercased())
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(theme.secondaryText)
            Text(value)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(highlighted ? theme.highlight : theme.text)
                .lineLimit(1)
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .themedSurface(Capsule(), classic: .white.opacity(highlighted ? 0.18 : 0.12), strong: highlighted)
    }
}

struct ChipPicker<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [Value]
    let label: (Value) -> String

    var body: some View {
        Menu {
            Picker(title, selection: $selection) {
                ForEach(options, id: \.self) { Text(label($0)).tag($0) }
            }
            .pickerStyle(.inline)
        } label: {
            ChipLabel(title: title, value: label(selection))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}

struct ToggleChip: View {
    let title: String
    @Binding var isOn: Bool
    var onLabel = "On"
    var offLabel = "Off"

    var body: some View {
        Button { isOn.toggle() } label: {
            ChipLabel(title: title, value: isOn ? onLabel : offLabel, highlighted: isOn)
        }
        .buttonStyle(.plain)
        .fixedSize()
    }
}

struct ActionChip: View {
    let title: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) { ChipLabel(title: title, value: label) }
            .buttonStyle(.plain)
            .fixedSize()
    }
}

struct SliderChip: View {
    @Environment(\.lensTheme) private var theme
    let title: String
    @Binding var value: Float
    let range: ClosedRange<Float>
    let format: (Float) -> String
    let reset: Float

    var body: some View {
        VStack(spacing: 1) {
            HStack(spacing: 6) {
                Text(title.uppercased())
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(theme.secondaryText)
                Button(format(value)) { value = reset }
                    .buttonStyle(.plain)
                    .font(.system(size: 9, weight: .semibold).monospacedDigit())
                    .foregroundStyle(value == reset ? theme.secondaryText : theme.highlight)
                    .help("Click to reset")
            }
            Slider(value: $value, in: range)
                .controlSize(.mini)
                .frame(width: 110)
        }
        .padding(.horizontal, 12).padding(.vertical, 5)
        .themedSurface(Capsule(), classic: .white.opacity(0.12))
        .tint(theme.isGlass ? Lagoon.accent : nil)
    }
}
