import SwiftUI

/// Pop-up note shown when a feature that costs extra CPU/memory is switched on.
struct CostNoteCard: View {
    @Environment(CameraModel.self) private var model
    let note: CostNote

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "gauge.with.dots.needle.67percent")
                .font(.system(size: 22))
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 6) {
                Text(note.title).font(.system(size: 13, weight: .semibold))
                Text(note.message)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Don’t Show Again") { model.dismissCostNote(mute: true) }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.white.opacity(0.7))
                    Spacer()
                    Button("Got It") { model.dismissCostNote(mute: false) }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                }
                .font(.system(size: 12))
            }
        }
        .foregroundStyle(.white)
        .padding(14)
        .frame(maxWidth: 440)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.15)))
        .shadow(radius: 12)
        .environment(\.colorScheme, .dark)
    }
}
