import AVFoundation
import SwiftUI

/// Every iOS camera feature that macOS makes available for the current camera,
/// most of them through Continuity Camera. Rows appear only when the camera supports them.
struct CameraFeaturesView: View {
    @Environment(CameraModel.self) private var model
    @Environment(\.lensTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var model = model
        let caps = model.capabilities
        let camera = model.cameras.first { $0.id == model.prefs.videoDeviceID }
        VStack(spacing: 0) {
            ThemedForm {
                Section {
                    LabeledContent("Camera", value: camera?.name ?? "None")
                    LabeledContent("Type", value: camera?.kind.title ?? "–")
                    if caps.minimumFocusDistance > 0 { LabeledContent("Closest focus", value: "\(caps.minimumFocusDistance) mm") }
                    if let desk = caps.deskViewCompanion {
                        Button("Switch to this iPhone’s Desk View (Ultra Wide)") { model.select(camera: desk) }
                    }
                }

                if !caps.flashModes.isEmpty || caps.responsiveCapture || model.mode == .photo {
                    Section("Photo") {
                        if !caps.flashModes.isEmpty {
                            Picker("Flash", selection: $model.prefs.flash) {
                                ForEach(caps.flashModes, id: \.self) { Text($0.label).tag($0) }
                            }
                        }
                        Picker("Quality", selection: $model.prefs.photoQuality) {
                            ForEach(PhotoQuality.allCases, id: \.self) { Text($0.label).tag($0) }
                        }
                        if caps.responsiveCapture {
                            Toggle("Responsive capture & zero shutter lag", isOn: $model.prefs.responsiveCapture)
                        }
                    }
                }

                Section("Video") {
                    if caps.colorSpaces.count > 1 {
                        Picker("Color", selection: $model.prefs.colorSpace) {
                            ForEach(caps.colorSpaces, id: \.self) { Text($0.label).tag($0) }
                        }
                    }
                    if caps.autoFrameRate {
                        Toggle("Auto frame rate (lowers fps in low light)", isOn: $model.prefs.autoFrameRate)
                    }
                    if caps.cinematic {
                        Toggle("Cinematic (depth-of-field video)", isOn: $model.prefs.cinematic)
                        if model.prefs.cinematic, let range = caps.apertureRange {
                            LabeledContent("Aperture  f/\(String(format: "%.1f", model.prefs.cinematicAperture))") {
                                Slider(value: $model.prefs.cinematicAperture, in: range).frame(width: 200)
                            }
                        }
                    }
                    if caps.torch {
                        LabeledContent(model.prefs.torchLevel > 0 ? "Torch  \(Int(model.prefs.torchLevel * 100))%" : "Torch  Off") {
                            Slider(value: $model.prefs.torchLevel, in: 0...1).frame(width: 200)
                        }
                    }
                    if caps.colorSpaces.count <= 1 && !caps.autoFrameRate && !caps.cinematic && !caps.torch {
                        Text("This camera has no extra video controls.").foregroundStyle(.secondary)
                    }
                }

                if !caps.reactions.isEmpty {
                    Section("Reactions") {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 84))], spacing: 8) {
                            ForEach(ReactionInfo.all.filter { caps.reactions.contains($0.raw) }, id: \.raw) { reaction in
                                Button { model.performReaction(reaction.raw) } label: {
                                    VStack(spacing: 3) {
                                        Image(systemName: reaction.symbol).font(.title3)
                                        Text(reaction.title).font(.caption2)
                                    }
                                    .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                        Text("Reactions are drawn into the video, so they’re recorded too.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }

                Section("System effects") {
                    if caps.centerStage {
                        Toggle("Center Stage (Ultra Wide, follows you)", isOn: Binding(get: { model.centerStageEnabled },
                                                                                       set: { model.setCenterStage($0) }))
                    }
                    EffectRow(title: "Portrait (background blur)", supported: caps.portraitEffect, on: AVCaptureDevice.isPortraitEffectEnabled)
                    EffectRow(title: "Studio Light", supported: caps.studioLight, on: AVCaptureDevice.isStudioLightEnabled)
                    EffectRow(title: "Background replacement", supported: caps.backgroundReplacement,
                              on: AVCaptureDevice.isBackgroundReplacementEnabled)
                    EffectRow(title: "Reaction gestures", supported: !caps.reactions.isEmpty, on: AVCaptureDevice.reactionEffectGesturesEnabled)
                    Button("Open Video Effects…") { model.showVideoEffects() }
                    Text("macOS lets only you switch these, from Control Center. Lens’s own Background removal (options tray) works with every camera.")
                        .font(.caption).foregroundStyle(.secondary)
                }

                Section("Not available on Mac") {
                    Text("Choosing the iPhone’s Telephoto/Ultra Wide lens, optical zoom, HDR video, Apple Log, stabilization modes, low-light boost, Live Photos and ProRAW are iOS-only APIs. macOS doesn’t expose them, even for Continuity Camera.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
        .frame(width: 520, height: 640)
        .themedWindow(theme)
        .task { await model.refreshCapabilities() }
    }
}

private struct EffectRow: View {
    let title: String
    let supported: Bool
    let on: Bool

    var body: some View {
        LabeledContent(title) {
            Text(!supported ? "Not supported" : on ? "On" : "Off")
                .foregroundStyle(supported && on ? .green : .secondary)
        }
    }
}
