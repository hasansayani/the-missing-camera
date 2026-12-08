import SwiftUI

struct SettingsView: View {
    @Environment(CameraModel.self) private var model
    @Environment(\.lensTheme) private var theme

    var body: some View {
        @Bindable var model = model
        ThemedForm {
            Section("Appearance") {
                Picker("Look", selection: $model.prefs.appearance) {
                    ForEach(AppAppearance.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                Text(model.prefs.appearance == .classic
                     ? "The iOS Camera look: black chrome, white text, yellow highlights. Always dark."
                     : "Glass controls on a tinted teal ground. Follows your Mac’s light or dark setting.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Saving") {
                Picker("Save to", selection: $model.prefs.destination) {
                    ForEach(SaveDestination.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                FolderRow(title: "Photos folder", url: $model.prefs.photoFolder)
                FolderRow(title: "Videos & audio folder", url: $model.prefs.videoFolder)
                if model.prefs.destination == .photos {
                    Text("Audio-only recordings always go to the Videos & audio folder, because Photos can’t store them.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Section("App") {
                Toggle("Show Lens in the menu bar", isOn: $model.prefs.showMenuBarIcon)
                Toggle("Hide the Dock icon (menu bar mode)", isOn: $model.prefs.hideDockIcon)
                    .disabled(!model.prefs.showMenuBarIcon)
                Toggle("Global keyboard shortcuts", isOn: $model.prefs.globalHotkeys)
                if model.prefs.globalHotkeys {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(HotKeys.modifierSymbols)R  Start / stop video recording")
                        Text("\(HotKeys.modifierSymbols)P  Take a photo")
                        Text("\(HotKeys.modifierSymbols)L  Show / hide the Lens window")
                        Text("\(HotKeys.modifierSymbols)S  Start / stop screen recording")
                    }
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                }
            }
            Section("Virtual Camera") {
                let vc = model.virtualCamera
                LabeledContent("Lens Camera") {
                    Text(vc.status.text)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                }
                HStack {
                    Button("Install") { vc.install() }
                    Button("Uninstall") { vc.uninstall() }
                    Button("Refresh") { vc.refreshStatus() }
                    Spacer()
                    Toggle("Send Lens output", isOn: Binding(get: { vc.isSending }, set: { model.setVirtualCamera($0) }))
                }
                Text("Other apps (FaceTime, Zoom, Meet) can pick “Lens Camera” and get Lens’s filters, LUTs and zoom. Installing needs Lens in /Applications and a build signed with a paid developer team. See README.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Performance") {
                Toggle("Pause the camera when the Lens window is hidden", isOn: $model.prefs.pauseWhenHidden)
                LabeledContent("Performance notes") {
                    Button("Show All Again") { model.prefs.mutedCostNotes = [] }
                        .disabled(model.prefs.mutedCostNotes.isEmpty)
                }
            }
        }
        .themedWindow(theme)
        .frame(width: 500)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct FolderRow: View {
    let title: String
    @Binding var url: URL

    var body: some View {
        LabeledContent(title) {
            HStack {
                Text(url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(.secondary)
                Button("Choose…") {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true
                    panel.canChooseFiles = false
                    panel.canCreateDirectories = true
                    panel.directoryURL = url
                    if panel.runModal() == .OK, let chosen = panel.url { url = chosen }
                }
            }
        }
    }
}
