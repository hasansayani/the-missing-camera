import SwiftUI

// MARK: Top bar: flash / options chevron or REC timer / format toggles, as on iOS.

struct TopBar: View {
    @Environment(CameraModel.self) private var model
    @Environment(\.lensTheme) private var theme

    var body: some View {
        ThemedGlassGroup(spacing: 12) {
            HStack(spacing: 12) {
                leading.frame(width: 90, alignment: .leading)
                Spacer()
                center
                Spacer()
                trailing.frame(minWidth: 90, alignment: .trailing)
            }
        }
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(theme.text)
        .buttonStyle(.plain)
    }

    @ViewBuilder private var leading: some View {
        if model.mode == .photo {
            Button { model.cycleFlash() } label: {
                Image(systemName: model.flashSymbol)
                    .foregroundStyle(model.flashIsActive ? theme.highlight : theme.text)
                    .font(.system(size: 16))
            }
            .help(model.hasRealFlash ? "iPhone flash: \(model.prefs.flash.label)" : "Screen flash")
        } else if model.usesMicrophone {
            AudioMeter(active: true).frame(width: 64, height: 12)
        } else if model.mode == .timeLapse {
            Label(model.prefs.timeLapseInterval.label, systemImage: "timelapse")
                .font(.system(size: 12, weight: .semibold))
        }
    }

    @ViewBuilder private var center: some View {
        if model.isRecording, let start = model.recordingStart {
            RecordingTimer(start: start)
        } else {
            Button { model.showOptions.toggle() } label: {
                Image(systemName: model.showOptions ? "chevron.down" : "chevron.up")
                    .font(.system(size: 13, weight: .bold))
                    .frame(width: 30, height: 22)
                    .themedSurface(Capsule(), classic: .white.opacity(model.showOptions ? 0.25 : 0.12), strong: model.showOptions)
            }
            .help("Camera options (⌥⌘O)")
        }
    }

    @ViewBuilder private var trailing: some View {
        if model.mode.isVideo, !model.isRecording {
            HStack(spacing: 10) {
                Button(model.prefs.codec.label) { model.cycleCodec() }
                    .foregroundStyle(model.prefs.codec.isProRes ? theme.highlight : theme.text)
                if model.mode == .slowMo {
                    Text(model.slowMoSizes[model.prefs.slowMoFPS]?.label ?? "–")
                    Text("·").foregroundStyle(theme.secondaryText)
                    Button(fpsLabel(model.prefs.slowMoFPS)) { model.cycleFrameRate() }
                        .disabled(model.slowMoRates.isEmpty)
                } else if let custom = model.prefs.customOutput {
                    Button(custom.detail) { model.showCustomFormat = true }
                        .foregroundStyle(theme.highlight)
                        .help("Custom output size: click to change")
                    if model.mode == .video {
                        Text("·").foregroundStyle(theme.secondaryText)
                        Button(fpsLabel(model.prefs.fps)) { model.cycleFrameRate() }
                    }
                } else {
                    Button(model.prefs.resolution?.label ?? "–") { model.cycleResolution() }
                        .help(model.prefs.resolution?.detail ?? "")
                    if model.mode == .video {
                        Text("·").foregroundStyle(theme.secondaryText)
                        Button(fpsLabel(model.prefs.fps)) { model.cycleFrameRate() }
                    }
                }
            }
            .padding(.horizontal, theme.isGlass ? 12 : 0)
            .padding(.vertical, theme.isGlass ? 6 : 0)
            .themedSurface(Capsule(), classic: .clear)
        }
    }
}

func fpsLabel(_ fps: Double) -> String {
    fps.rounded() == fps ? String(Int(fps)) : String(format: "%.2f", fps)
}

struct RecordingTimer: View {
    let start: Date
    var body: some View {
        TimelineView(.periodic(from: start, by: 1)) { context in
            let s = max(0, Int(context.date.timeIntervalSince(start)))
            Text(String(format: "%02d:%02d:%02d", s / 3600, s / 60 % 60, s % 60))
                .font(.system(size: 15, weight: .medium).monospacedDigit())
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(.red, in: RoundedRectangle(cornerRadius: 5))
        }
    }
}

/// Audio meter that redraws at 15 Hz only while it's on screen and active.
struct AudioMeter: View {
    @Environment(CameraModel.self) private var model
    var active: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 15, paused: !active)) { _ in
            let levels = model.engine.audioLevels()
            VStack(spacing: 2) {
                ForEach(Array(levels.prefix(2).enumerated()), id: \.offset) { _, db in
                    MeterBar(level: Self.normalize(db))
                }
                if levels.isEmpty { MeterBar(level: 0) }
            }
        }
    }

    static func normalize(_ db: Float) -> CGFloat { CGFloat(max(0, min(1, (db + 60) / 60))) }
}

private struct MeterBar: View {
    @Environment(\.lensTheme) private var theme
    let level: CGFloat
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(theme.isGlass ? Lagoon.track : .white.opacity(0.15))
                Capsule()
                    .fill(level > 0.92 ? Color.red : level > 0.75 ? .yellow : .green)
                    .frame(width: geo.size.width * level)
            }
        }
    }
}

// MARK: Bottom bar: mode carousel + thumbnail / shutter / camera switch.

struct BottomBar: View {
    var body: some View {
        VStack(spacing: 16) {
            ModeCarousel()
            ThemedGlassGroup(spacing: 24) {
                HStack {
                    ThumbnailButton()
                    Spacer()
                    ShutterButton()
                    Spacer()
                    CameraSwitchButton()
                }
            }
            .frame(maxWidth: 380)
        }
        .frame(maxWidth: .infinity)
    }
}

struct ModeCarousel: View {
    @Environment(CameraModel.self) private var model
    @Environment(\.lensTheme) private var theme

    var body: some View {
        HStack(spacing: 24) {
            ForEach(CaptureMode.allCases.filter(\.isAvailable)) { mode in
                Button(mode.title) { model.select(mode: mode) }
                    .buttonStyle(.plain)
                    .font(.system(size: 13, weight: .semibold))
                    .kerning(1.2)
                    .foregroundStyle(mode == model.mode ? theme.highlight : theme.unselectedText)
                    // Lagoon: the selected mode sits on a raised (glassStrong) capsule.
                    .padding(.horizontal, theme.isGlass ? 10 : 0)
                    .padding(.vertical, theme.isGlass ? 6 : 0)
                    .background {
                        if theme.isGlass, mode == model.mode { Capsule().fill(Lagoon.glassStrong) }
                    }
            }
        }
        .padding(.horizontal, theme.isGlass ? 6 : 0)
        .padding(.vertical, theme.isGlass ? 4 : 0)
        .themedSurface(Capsule(), classic: .clear)
        .opacity(model.isRecording ? 0 : 1)
        .disabled(model.isRecording)
        .animation(.easeOut(duration: 0.2), value: model.isRecording)
    }
}

struct ShutterButton: View {
    @Environment(CameraModel.self) private var model
    @Environment(\.lensTheme) private var theme
    @State private var pressed = false

    var body: some View {
        ZStack {
            Circle().stroke(theme.shutterRing, lineWidth: 4).frame(width: 74, height: 74)
                .themedSurface(Circle(), classic: .clear)
            inner.scaleEffect(pressed ? 0.88 : 1)
            if model.burstCount > 0 {
                Text("\(model.burstCount)")
                    .font(.system(size: 20, weight: .semibold).monospacedDigit())
                    .foregroundStyle(theme.onAccent)
            }
        }
        .frame(width: 80, height: 80)
        .contentShape(Circle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    if !pressed { pressed = true; model.shutterDown() }
                }
                .onEnded { _ in
                    pressed = false
                    model.shutterUp()
                }
        )
        .animation(.spring(duration: 0.25), value: model.isRecording)
        .animation(.easeOut(duration: 0.1), value: pressed)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(model.mode == .photo ? "Take photo" : model.isRecording ? "Stop recording" : "Record")
    }

    @ViewBuilder private var inner: some View {
        if model.mode == .photo {
            Circle().fill(theme.photoShutterFill).frame(width: 62, height: 62)
        } else {
            let size: CGFloat = model.isRecording ? 28 : 62
            RoundedRectangle(cornerRadius: model.isRecording ? 6 : 31)
                .fill(.red)
                .frame(width: size, height: size)
        }
    }
}

struct ThumbnailButton: View {
    @Environment(CameraModel.self) private var model
    @Environment(\.lensTheme) private var theme

    var body: some View {
        Button { model.openLast() } label: {
            ZStack {
                if let image = model.thumbnail {
                    Image(nsImage: image).resizable().scaledToFill()
                } else if model.lastWasAudio {
                    Image(systemName: "waveform").font(.system(size: 22)).foregroundStyle(theme.text)
                } else {
                    Color.clear.themedSurface(RoundedRectangle(cornerRadius: 8), classic: .white.opacity(0.08))
                }
            }
            .frame(width: 52, height: 52)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(theme.isGlass ? Lagoon.glassBorder : .white.opacity(0.3)))
        }
        .buttonStyle(.plain)
        .help("Open the last capture")
    }
}

struct CameraSwitchButton: View {
    @Environment(CameraModel.self) private var model
    @Environment(\.lensTheme) private var theme
    @State private var showingList = false

    var body: some View {
        Button { showingList.toggle() } label: {
            Image(systemName: currentKind?.symbol ?? "arrow.triangle.2.circlepath")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(theme.text)
                .frame(width: 52, height: 52)
                .themedSurface(Circle(), classic: .white.opacity(0.15))
        }
        .buttonStyle(.plain)
        .popover(isPresented: $showingList, arrowEdge: .top) {
            CameraList { showingList = false }
                .environment(model)
        }
        .help("Choose a camera (⌘K switches to the next one)")
        .disabled(model.isRecording || model.mode == .audio)
        .opacity(model.mode == .audio ? 0.3 : 1)
    }

    private var currentKind: CameraKind? {
        model.cameras.first { $0.id == model.prefs.videoDeviceID }?.kind
    }
}

/// Every connected camera, grouped by type, with its best resolution and frame rate.
struct CameraList: View {
    @Environment(CameraModel.self) private var model
    let onPick: () -> Void

    private var groups: [(kind: CameraKind, devices: [DeviceInfo])] {
        Dictionary(grouping: model.cameras, by: \.kind)
            .sorted { $0.key < $1.key }
            .map { ($0.key, $0.value) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if model.cameras.isEmpty {
                    Text("No cameras found.").foregroundStyle(.secondary)
                }
                ForEach(groups, id: \.kind) { group in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(group.kind.title.uppercased())
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        ForEach(group.devices) { device in row(device) }
                        if group.kind == .iPhone {
                            Text("macOS chooses the iPhone lens; apps can’t pick it directly. For the Ultra Wide, use Desk View or turn on Center Stage.")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                Button {
                    onPick()
                    model.showFeatures = true
                } label: { Label("Camera Features…", systemImage: "slider.horizontal.3") }
                Divider()
                Text("Don’t see your iPhone? Keep it near the Mac, locked, held still in landscape, signed in to the same Apple Account, with Wi-Fi and Bluetooth on.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
        }
        .frame(width: 360)
        .frame(maxHeight: 480)
    }

    private func row(_ device: DeviceInfo) -> some View {
        let selected = device.id == model.prefs.videoDeviceID
        return VStack(alignment: .leading, spacing: 6) {
            Button {
                model.select(camera: device.id)
                onPick()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: device.kind.symbol)
                        .font(.system(size: 16))
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(device.name).font(.body.weight(selected ? .semibold : .regular))
                        Text(device.detail).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if selected { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                }
                .padding(.horizontal, 8).padding(.vertical, 6)
                .background(selected ? Color.accentColor.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if selected, device.centerStage {
                Toggle("Center Stage (Ultra Wide, follows you)", isOn: Binding(get: { model.centerStageEnabled },
                                                                               set: { model.setCenterStage($0) }))
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .font(.caption)
                    .padding(.leading, 42)
            }
        }
    }
}
