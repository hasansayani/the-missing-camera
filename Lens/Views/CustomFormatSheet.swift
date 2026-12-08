import SwiftUI

/// Any output size (GPU crop + scale from the sensor) and any frame rate up to the camera's maximum.
struct CustomFormatSheet: View {
    @Environment(CameraModel.self) private var model
    @Environment(\.lensTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var width = 1920
    @State private var height = 1080
    @State private var fps = 30.0
    @State private var useCustomSize = false

    private let presets: [(String, Int, Int)] = [
        ("Square 1:1", 1080, 1080), ("Vertical 9:16", 1080, 1920), ("Portrait 4:5", 1080, 1350),
        ("HD 720p", 1280, 720), ("Full HD", 1920, 1080), ("Cinema 2.39:1", 2560, 1072),
        ("Ultrawide 21:9", 2560, 1080), ("DCI 2K", 2048, 1080), ("4K UHD", 3840, 2160), ("DCI 4K", 4096, 2160),
    ]
    private let ratePresets: [Double] = [12, 15, 20, 23.976, 24, 25, 29.97, 30, 48, 50, 59.94, 60]

    var body: some View {
        @Bindable var model = model
        let sensor = model.activeDims
        VStack(alignment: .leading, spacing: 18) {
            Text("Custom Format").font(.title2.weight(.semibold))

            GroupBox("Output size") {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle("Use a custom size (cropped and scaled on the GPU)", isOn: $useCustomSize)
                    if useCustomSize {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 6)], spacing: 6) {
                            ForEach(presets, id: \.0) { name, w, h in
                                Button { width = w; height = h } label: {
                                    VStack(spacing: 1) {
                                        Text(name).font(.caption.weight(.semibold))
                                        Text("\(w)×\(h)").font(.caption2).foregroundStyle(.secondary)
                                    }
                                    .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.bordered)
                                .tint(width == w && height == h ? .accentColor : nil)
                            }
                        }
                        HStack {
                            TextField("Width", value: $width, format: .number).frame(width: 80)
                            Text("×")
                            TextField("Height", value: $height, format: .number).frame(width: 80)
                            Button { swap(&width, &height) } label: { Image(systemName: "arrow.left.arrow.right") }
                                .help("Swap to portrait / landscape")
                            Spacer()
                        }
                        .textFieldStyle(.roundedBorder)
                        if let sensor, width > Int(sensor.width) || height > Int(sensor.height) {
                            Label("Larger than the camera’s \(sensor.detail): it will be upscaled.", systemImage: "exclamationmark.triangle")
                                .font(.caption).foregroundStyle(.orange)
                        }
                        Text("Move the crop with the Crop chip in the options tray.")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text("Recording at the camera’s native \(sensor?.detail ?? "size").")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(6)
            }

            GroupBox("Frame rate") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        TextField("fps", value: $fps, format: .number.precision(.fractionLength(0...3)))
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 90)
                        Text("fps (1 – \(fpsLabel(model.maxFrameRate)))").foregroundStyle(.secondary)
                    }
                    HStack(spacing: 6) {
                        ForEach(ratePresets.filter { $0 <= model.maxFrameRate + 0.01 }, id: \.self) { rate in
                            Button(fpsLabel(rate)) { fps = rate }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .tint(abs(fps - rate) < 0.001 ? .accentColor : nil)
                        }
                    }
                    Text("If the camera can’t run at this rate itself, Lens records from the next higher rate and keeps exactly this many frames per second.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(6)
            }

            HStack {
                Button("Reset to Camera Native") {
                    model.setCustomOutput(nil)
                    dismiss()
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Apply") {
                    model.setCustomOutput(useCustomSize ? Dims(width: Int32(clamp(width)), height: Int32(clamp(height))) : nil)
                    let rate = min(max(fps, 1), model.maxFrameRate)
                    if abs(rate - model.prefs.fps) > 0.0005 { model.setCustomFrameRate(rate) }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(22)
        .frame(width: 560)
        .themedWindow(theme)
        .onAppear {
            useCustomSize = model.prefs.customOutput != nil
            width = Int(model.prefs.customOutput?.width ?? model.activeDims?.width ?? 1920)
            height = Int(model.prefs.customOutput?.height ?? model.activeDims?.height ?? 1080)
            fps = model.prefs.fps
        }
    }

    private func clamp(_ v: Int) -> Int { min(max(v, 16), 8192) & ~1 }
}
