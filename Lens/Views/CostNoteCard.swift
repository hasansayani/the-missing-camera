import SwiftUI

/// Pop-up note shown when a feature that costs extra CPU/memory is switched on.
struct CostNoteCard: View {
    @Environment(CameraModel.self) private var model
    @Environment(\.lensTheme) private var theme
    let note: CostNote

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "gauge.with.dots.needle.67percent")
                .font(.system(size: 22))
                .foregroundStyle(theme.isGlass ? Lagoon.warning : .orange)
            VStack(alignment: .leading, spacing: 6) {
                Text(note.title).font(.system(size: 13, weight: .semibold))
                Text(note.message)
                    .font(.system(size: 12))
                    .foregroundStyle(theme.isGlass ? Lagoon.textSecondary : .white.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Don’t Show Again") { model.dismissCostNote(mute: true) }
                        .buttonStyle(.borderless)
                        .foregroundStyle(theme.isGlass ? Lagoon.accentInk : .white.opacity(0.7))
                    Spacer()
                    gotIt
                }
                .font(.system(size: 12))
            }
        }
        .foregroundStyle(theme.text)
        .padding(14)
        .frame(maxWidth: 440)
        .modifier(CardBackground(glass: theme.isGlass))
        .themedColorScheme(theme)
    }

    /// Classic: the system prominent button. Lagoon: accent capsule with onAccent text
    /// (white on the teal accent would fail WCAG AA).
    @ViewBuilder private var gotIt: some View {
        if theme.isGlass {
            Button("Got It") { model.dismissCostNote(mute: false) }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Lagoon.onAccent)
                .padding(.horizontal, 14).padding(.vertical, 5)
                .background(Lagoon.accent, in: Capsule())
        } else {
            Button("Got It") { model.dismissCostNote(mute: false) }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
        }
    }
}

/// Classic: dark frosted material (unchanged). Lagoon: Liquid Glass card, radius 16.
private struct CardBackground: ViewModifier {
    let glass: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if glass {
            content.themedSurface(RoundedRectangle(cornerRadius: Lagoon.cornerRadius), classic: .clear)
        } else {
            content
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.15)))
                .shadow(radius: 12)
        }
    }
}
