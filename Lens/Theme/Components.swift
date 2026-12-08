import SwiftUI

/// The tinted ground with soft colour light behind the glass.
struct LagoonBackground: View {
    var body: some View {
        ZStack {
            Lagoon.ground
            Circle().fill(Lagoon.accent.opacity(0.45)).frame(width: 320).blur(radius: 70).offset(x: -130, y: -260)
            Circle().fill(Lagoon.area(6).opacity(0.35)).frame(width: 280).blur(radius: 70).offset(x: 150, y: 40)
            Circle().fill(Lagoon.area(5).opacity(0.35)).frame(width: 300).blur(radius: 70).offset(x: -90, y: 360)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// A glass card: the main content container.
struct GlassCard<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) { content }
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(.regular, in: .rect(cornerRadius: Lagoon.cornerRadius))
    }
}

struct SectionLabel: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text.uppercased())
            .font(.caption.weight(.semibold))
            .tracking(0.8)
            .foregroundStyle(Lagoon.textSecondary)
            .accessibilityAddTraits(.isHeader)
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 52)
            .foregroundStyle(Lagoon.onAccent)
            .background(Capsule().fill(Lagoon.accent))
            .shadow(color: Lagoon.accent.opacity(0.4), radius: 10, y: 6)
            .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.45)
            .contentShape(Capsule())
    }
}

struct GlassButtonStyle: ButtonStyle {
    var fullWidth = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .padding(.horizontal, 18)
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: 48)
            .foregroundStyle(Lagoon.text)
            .glassEffect(.regular.interactive(), in: .capsule)
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

struct AreaDot: View {
    let colorIndex: Int
    var size: CGFloat = 9

    var body: some View {
        Circle().fill(Lagoon.area(colorIndex)).frame(width: size, height: size).accessibilityHidden(true)
    }
}

/// Area colour always comes with the area's name.
struct AreaChip: View {
    let name: String
    let colorIndex: Int
    var selected = false

    var body: some View {
        HStack(spacing: 6) {
            AreaDot(colorIndex: colorIndex, size: 8)
            Text(name).font(.subheadline.weight(.semibold))
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 32)
        .foregroundStyle(Lagoon.text)
        .background(Capsule().fill(Lagoon.area(colorIndex).opacity(selected ? 0.34 : 0.2)))
        .overlay(Capsule().strokeBorder(Lagoon.area(colorIndex).opacity(selected ? 0.9 : 0.5), lineWidth: selected ? 2 : 1))
    }
}

struct ProgressTrack: View {
    let fraction: Double
    var color: Color = Lagoon.accent

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Lagoon.track)
                Capsule().fill(color).frame(width: geo.size.width * min(1, max(0, fraction)))
            }
        }
        .frame(height: 8)
        .accessibilityElement()
        .accessibilityValue("\(Int((min(1, max(0, fraction)) * 100).rounded())) percent")
    }
}

/// Simple flowing layout for chips.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            maxX = max(maxX, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: min(maxX, width), height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

extension View {
    /// Standard screen chrome: Lagoon background, primary text colour, accent-ink tint.
    func lagoonScreen() -> some View {
        self
            .scrollContentBackground(.hidden)
            .background(LagoonBackground())
            .foregroundStyle(Lagoon.text)
            .tint(Lagoon.accentInk)
    }
}

enum Format {
    static func minutes(_ total: Int) -> String {
        let h = total / 60, m = total % 60
        if h == 0 { return "\(m)m" }
        return m == 0 ? "\(h)h" : "\(h)h \(m)m"
    }

    static func hours(_ value: Double) -> String {
        value == value.rounded() ? "\(Int(value))h" : String(format: "%.1fh", value)
    }

    static func time(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }
}

/// Frosted glass behind grouped form rows (instead of the system's opaque white).
struct GlassRowBackground: View {
    var body: some View {
        Rectangle().fill(.ultraThinMaterial).overlay(Lagoon.glass)
    }
}

/// A Form whose rows sit on glass over the Lagoon background.
struct LagoonForm<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        Form {
            Group { content }
                .listRowBackground(GlassRowBackground())
                .buttonStyle(RowButtonStyle())
        }
    }
}

/// Action rows in a form: accent-ink text (red when destructive), whole row tappable.
struct RowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        RowButton(configuration: configuration)
    }

    private struct RowButton: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .foregroundStyle(configuration.role == .destructive ? Color.red : Lagoon.accentInk)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .opacity(isEnabled ? (configuration.isPressed ? 0.55 : 1) : 0.4)
        }
    }
}
