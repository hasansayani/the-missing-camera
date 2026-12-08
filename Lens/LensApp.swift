import SwiftUI

@main
struct LensApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = CameraModel()

    var body: some Scene {
        @Bindable var model = model

        Window("Lens", id: "camera") {
            CameraView()
                .environment(model)
                .environment(\.lensTheme, model.theme)
                .frame(minWidth: 640, minHeight: 560)
                .task { await model.start() }
                .onAppear { appDelegate.model = model }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1080, height: 800)
        .commands { CaptureCommands(model: model) }

        Window("Gallery", id: "gallery") {
            GalleryView().environment(model).environment(\.lensTheme, model.theme)
        }
        .defaultSize(width: 980, height: 640)
        .keyboardShortcut("g", modifiers: [.command, .shift])

        MenuBarExtra(isInserted: $model.prefs.showMenuBarIcon) {
            MenuBarContent().environment(model)
        } label: {
            Image(systemName: model.isRecording ? "record.circle.fill" : "camera.aperture")
        }

        Settings {
            SettingsView().environment(model).environment(\.lensTheme, model.theme)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: CameraModel?

    /// With the menu bar icon on, closing the window keeps Lens running (and the camera off).
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !(model?.prefs.showMenuBarIcon ?? true)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { model?.showMainWindow() }
        return true
    }
}

struct CaptureCommands: Commands {
    let model: CameraModel
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandMenu("Capture") {
            Button(shutterTitle) { model.shutterPressed() }
                .keyboardShortcut(.space, modifiers: [])
            Button(model.showOptions ? "Hide Options" : "Show Options") { model.showOptions.toggle() }
                .keyboardShortcut("o", modifiers: [.command, .option])
            Divider()
            ForEach(Array(CaptureMode.allCases.filter(\.isAvailable).enumerated()), id: \.element) { index, mode in
                Button(mode.title.capitalized) { model.select(mode: mode) }
                    .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
            }
            Divider()
            Button("Next Camera") { model.nextCamera() }
                .keyboardShortcut("k", modifiers: .command)
            Button("Zoom In") { model.setZoom(model.prefs.zoom + 0.5) }
                .keyboardShortcut("=", modifiers: .command)
            Button("Zoom Out") { model.setZoom(model.prefs.zoom - 0.5) }
                .keyboardShortcut("-", modifiers: .command)
            Button("Reset Adjustments") { model.resetAdjustments() }
                .keyboardShortcut("0", modifiers: .command)
            Divider()
            Button("Gallery") { openWindow(id: "gallery") }
                .keyboardShortcut("g", modifiers: .command)
        }
    }

    private var shutterTitle: String {
        switch model.mode {
        case .photo: "Take Photo"
        default: model.isRecording ? "Stop Recording" : "Start Recording"
        }
    }
}
