import ScreenCaptureKit
import SwiftUI

/// Setup panel for Screen mode: what to record, plus camera-bubble and audio options.
struct ScreenModeView: View {
    @Environment(CameraModel.self) private var model
    @Environment(\.lensTheme) private var theme

    var body: some View {
        @Bindable var model = model
        let screen = model.screen
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if screen.permissionDenied {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Screen recording permission needed", systemImage: "exclamationmark.triangle.fill")
                            // Lagoon: text stays AA-readable; the yellow token is for fills only.
                            .foregroundStyle(theme.isGlass ? Lagoon.text : .yellow)
                        Text("Allow Lens in System Settings › Privacy & Security › Screen & System Audio Recording, then reopen Lens.")
                            .font(.callout).foregroundStyle(theme.isGlass ? Lagoon.textSecondary : .white.opacity(0.8))
                        Button("Open Privacy Settings") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                }

                Picker("Record", selection: $model.prefs.screenWindowMode) {
                    Text("Entire Screen").tag(false)
                    Text("Single Window").tag(true)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 320)

                HStack {
                    if model.prefs.screenWindowMode {
                        Picker("Window", selection: $model.prefs.screenWindowID) {
                            Text("Choose a window").tag(UInt32?.none)
                            ForEach(screen.windows, id: \.windowID) { window in
                                Text("\(window.owningApplication?.applicationName ?? "App") — \(window.title ?? "")")
                                    .tag(UInt32?.some(window.windowID))
                            }
                        }
                    } else {
                        Picker("Display", selection: $model.prefs.screenDisplayID) {
                            Text("Main display").tag(UInt32?.none)
                            ForEach(Array(screen.displays.enumerated()), id: \.element.displayID) { index, display in
                                Text("Display \(index + 1) — \(display.width)×\(display.height) pt")
                                    .tag(UInt32?.some(display.displayID))
                            }
                        }
                    }
                    Button { Task { await screen.refresh() } } label: { Image(systemName: "arrow.clockwise") }
                        .help("Refresh the list")
                }
                .frame(maxWidth: 520)

                HStack(alignment: .top, spacing: 28) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("CAMERA").font(.caption.weight(.semibold)).foregroundStyle(theme.secondaryText)
                        Toggle("Camera bubble", isOn: $model.prefs.screenCameraBubble)
                        Picker("Size", selection: $model.prefs.bubbleSize) {
                            ForEach(BubbleSize.allCases, id: \.self) { Text($0.label).tag($0) }
                        }
                        .disabled(!model.prefs.screenCameraBubble)
                        Picker("Shape", selection: $model.prefs.bubbleShape) {
                            ForEach(BubbleShape.allCases, id: \.self) { Text($0.label).tag($0) }
                        }
                        .disabled(!model.prefs.screenCameraBubble)
                    }
                    .frame(width: 210)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("AUDIO & VIDEO").font(.caption.weight(.semibold)).foregroundStyle(theme.secondaryText)
                        Toggle("System audio", isOn: $model.prefs.screenSystemAudio)
                        Toggle("Microphone (\(micName))", isOn: $model.prefs.screenMicrophone)
                        Toggle("Show cursor", isOn: $model.prefs.screenShowsCursor)
                        Picker("Frame rate", selection: $model.prefs.screenFPS) {
                            Text("30 fps").tag(30)
                            Text("60 fps").tag(60)
                        }
                        Picker("Codec", selection: $model.prefs.screenCodec) {
                            Text("HEVC").tag(VideoCodec.hevc)
                            Text("H.264").tag(VideoCodec.h264)
                        }
                        Toggle("Hide Lens while recording", isOn: $model.prefs.hideLensWhileScreenRecording)
                    }
                    .frame(width: 260)

                    if model.prefs.screenCameraBubble {
                        PreviewView(session: model.engine.session, mirrored: model.prefs.mirrorPreview,
                                    cornerRadius: model.prefs.bubbleShape == .circle ? 60 : 16)
                            .frame(width: 120, height: 120)
                    }
                }

                Text("Stop with the bubble’s stop button, the menu bar icon, or \(HotKeys.modifierSymbols)S.")
                    .font(.caption).foregroundStyle(theme.secondaryText)
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(theme.text)
        .background { ThemedBackground() }
        .tint(theme.isGlass ? Lagoon.accentInk : nil)
        .task { await screen.refresh() }
    }

    private var micName: String {
        model.microphones.first { $0.id == model.prefs.audioDeviceID }?.name ?? "none"
    }
}
