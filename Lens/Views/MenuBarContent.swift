import SwiftUI

/// Menu bar mode: quick capture without the main window.
struct MenuBarContent: View {
    @Environment(CameraModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        @Bindable var model = model
        Text(model.statusLine)
        Divider()
        Button("Take Photo") { model.takePhotoAnywhere() }
        Button(model.isRecording && !model.isScreenRecording ? "Stop Recording" : "Record Video") {
            model.toggleRecordingAnywhere()
        }
        .disabled(model.isScreenRecording)
        Button(model.isScreenRecording ? "Stop Screen Recording" : "Record Screen") {
            model.toggleScreenRecordingAnywhere()
        }
        .disabled(model.isRecording && !model.isScreenRecording)
        Divider()
        Button("Show Lens") { model.showMainWindow() }
        Button("Gallery") {
            openWindow(id: "gallery")
            NSApp.activate()
        }
        Divider()
        Toggle("Hide Dock Icon", isOn: $model.prefs.hideDockIcon)
        Toggle("Global Shortcuts (\(HotKeys.modifierSymbols)R / P / L)", isOn: $model.prefs.globalHotkeys)
        Divider()
        SettingsLink { Text("Settings…") }
        Button("Quit Lens") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
