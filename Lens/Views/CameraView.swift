import SwiftUI

struct CameraView: View {
    @Environment(CameraModel.self) private var model
    @Environment(\.lensTheme) private var theme
    @Environment(\.openWindow) private var openWindow
    @State private var zoomAtGestureStart: Double?

    var body: some View {
        @Bindable var model = model
        content
            .onAppear { model.openWindowAction = openWindow }
            .sheet(isPresented: $model.showCustomFormat) { CustomFormatSheet().environment(model) }
            .sheet(isPresented: $model.showFeatures) { CameraFeaturesView().environment(model) }
    }

    private var content: some View {
        ZStack {
            ThemedBackground()      // Classic: black; Lagoon Glass: tinted ground + ambient light
            VStack(spacing: 0) {
                TopBar()
                    .frame(height: 44)
                    .padding(.leading, 78)      // clear the traffic-light buttons
                    .padding(.trailing, 16)
                viewfinder
                BottomBar()
                    .padding(.top, 12)
                    .padding(.bottom, 18)
            }
            if model.isFlashing { Color.white }
            if let text = model.accessDenied { PermissionView(text: text) }
        }
        .ignoresSafeArea()
        .themedColorScheme(theme)   // Classic is always dark; Lagoon follows the system
        .animation(.easeOut(duration: 0.2), value: model.showOptions)
        .animation(.easeOut(duration: 0.12), value: model.countdown)
        .animation(.spring(duration: 0.3), value: model.costNote)
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(.leftArrow) { model.stepMode(-1); return .handled }
        .onKeyPress(.rightArrow) { model.stepMode(1); return .handled }
    }

    private func videoRect(in size: CGSize) -> CGRect {
        let bounds = CGRect(origin: .zero, size: size)
        guard let d = model.displayDims, d.width > 0, d.height > 0 else { return bounds }
        return centeredRect(in: bounds, ratio: CGFloat(d.width) / CGFloat(d.height))
    }

    private var viewfinder: some View {
        GeometryReader { geo in
            let rect = videoRect(in: geo.size)
            ZStack {
                PreviewView(session: model.engine.session,
                            enabled: !model.usesProcessedPreview && model.mode != .screen,
                            mirrored: model.prefs.mirrorPreview) { model.attach(window: $0) }
                if model.usesProcessedPreview {
                    MetalPreview(processor: model.engine.processor)
                }

                if model.mode == .audio {
                    AudioModeView()
                } else if model.mode == .screen {
                    ScreenModeView()
                } else {
                    GuideOverlay(rect: rect)
                    Color.clear
                        .contentShape(Rectangle())
                        .gesture(SpatialTapGesture().onEnded { value in
                            // ⌥-click locks focus and exposure (iOS: long-press for AE/AF Lock).
                            model.focus(at: value.location, in: rect, lock: NSEvent.modifierFlags.contains(.option))
                        })
                        .gesture(MagnifyGesture()
                            .onChanged { value in
                                let base = zoomAtGestureStart ?? model.prefs.zoom
                                zoomAtGestureStart = base
                                model.setZoom(base * value.magnification)
                            }
                            .onEnded { _ in zoomAtGestureStart = nil })
                    if let indicator = model.focusIndicator { FocusBox(indicator: indicator) }
                }

                VStack(spacing: 8) {
                    HStack(alignment: .top) {
                        Spacer()
                        if model.prefs.histogram, model.cameraActive {
                            HistogramView(bins: model.histogramBins).padding(12)
                        }
                    }
                    Spacer()
                }

                if let n = model.countdown {
                    Text("\(n)")
                        .font(.system(size: 140, weight: .thin))
                        .foregroundStyle(.white)
                        .shadow(radius: 8)
                        .contentTransition(.numericText(countsDown: true))
                }
                if model.isBlinking { Color.black }

                VStack(spacing: 10) {
                    if model.isAEAFLocked {
                        Button { model.unlockAEAF() } label: {
                            Text("AE/AF LOCK")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(theme.onAccent)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(theme.accentFill, in: RoundedRectangle(cornerRadius: 3))
                        }
                        .buttonStyle(.plain)
                        .help("Click to unlock")
                        .padding(.top, 10)
                    }
                    if let message = model.message { Toast(text: message).padding(.top, 10) }
                    if let note = model.costNote {
                        CostNoteCard(note: note)
                            .padding(.top, 10)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                    Spacer()
                    if model.cameraActive, model.mode != .screen { ZoomPills() }
                    if model.showOptions && !model.isRecording {
                        OptionsTray().transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .padding(.bottom, model.showOptions ? 0 : 10)
            }
        }
        .clipped()
    }
}

struct Toast: View {
    @Environment(\.lensTheme) private var theme
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(theme.text)
            .padding(.horizontal, 14).padding(.vertical, 7)
            .themedSurface(Capsule(), classic: .black.opacity(0.7))
    }
}

struct PermissionView: View {
    @Environment(\.lensTheme) private var theme
    let text: String
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "video.slash.fill").font(.system(size: 44))
            Text(text).multilineTextAlignment(.center).frame(maxWidth: 360)
            Button("Open Privacy Settings") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
                    NSWorkspace.shared.open(url)
                }
            }
        }
        .foregroundStyle(theme.text)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { ThemedBackground() }
    }
}

struct AudioModeView: View {
    @Environment(CameraModel.self) private var model
    @Environment(\.lensTheme) private var theme

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "mic.fill")
                .font(.system(size: 54))
                .foregroundStyle(model.isRecording ? .red : theme.text)
            Text(model.microphones.first { $0.id == model.prefs.audioDeviceID }?.name ?? "No microphone")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(theme.secondaryText)
            AudioMeter(active: true).frame(width: 320, height: 36)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { ThemedBackground() }
    }
}
