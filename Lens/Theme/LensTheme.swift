import SwiftUI

/// The app-wide look, chosen in Settings › Appearance.
/// - classic: the original iOS-Camera look: black chrome, white text, yellow highlights, always dark.
/// - lagoonGlass: the Lagoon Glass design language: glass chrome on a tinted teal ground,
///   follows the system light/dark setting. Tokens and components: Lagoon.swift, Components.swift.
nonisolated enum AppAppearance: String, CaseIterable, Codable, Sendable {
    case classic, lagoonGlass

    var label: String { self == .classic ? "Classic" : "Lagoon Glass" }
}

/// Lagoon Glass tokens used by Lens that Lagoon.swift doesn't define (selected glass, glass border).
extension Lagoon {
    /// Selected segment, pressed, raised glass: white 74% light / 13% dark.
    static let glassStrong = Color(light: 0xFFFFFF, dark: 0xFFFFFF, lightOpacity: 0.74, darkOpacity: 0.13)
    /// 1px stroke on all glass: white 80% light / 16% dark.
    static let glassBorder = Color(light: 0xFFFFFF, dark: 0xFFFFFF, lightOpacity: 0.80, darkOpacity: 0.16)
}

/// Every colour the camera chrome needs, resolved for the current appearance.
/// Views read this instead of hard-coding colours, so the two looks differ only in style,
/// never in layout or behaviour. The `classic` values are exactly the original colours.
struct LensTheme {
    let appearance: AppAppearance

    var isGlass: Bool { appearance == .lagoonGlass }

    /// Primary text and icons on the chrome.
    var text: Color { isGlass ? Lagoon.text : .white }
    /// Small titles (chip titles, captions).
    var secondaryText: Color { isGlass ? Lagoon.textSecondary : .white.opacity(0.6) }
    /// Unselected items in the mode strip.
    var unselectedText: Color { isGlass ? Lagoon.textSecondary : .white.opacity(0.85) }
    /// Selected/active text and icons (selected mode, active chips, active zoom).
    /// Lagoon uses accentInk: the bright accent is never used for text (DESIGN.md §2).
    var highlight: Color { isGlass ? Lagoon.accentInk : .yellow }
    /// Fills that carry a label (AE/AF LOCK badge) and the focus box.
    var accentFill: Color { isGlass ? Lagoon.accent : .yellow }
    /// Text on `accentFill`.
    var onAccent: Color { isGlass ? Lagoon.onAccent : .black }
    /// Outer ring of the shutter button.
    var shutterRing: Color { isGlass ? Lagoon.text : .white }
    /// Inner disc of the photo shutter (video/record stays red in both looks: it means "recording").
    var photoShutterFill: Color { isGlass ? Lagoon.accent : .white }
    /// Classic is always dark (like the iOS camera); Lagoon follows the system.
    var colorScheme: ColorScheme? { isGlass ? nil : .dark }

    static let classic = LensTheme(appearance: .classic)
}

extension EnvironmentValues {
    @Entry var lensTheme: LensTheme = .classic
    /// True inside a glass container (e.g. the options tray). Surfaces there use a plain translucent
    /// fill instead of glass: glass on glass is discouraged and, over live video, every extra glass
    /// layer is re-rendered on every frame.
    @Entry var insideGlass = false
}

/// A chrome surface: Classic draws a flat translucent fill; Lagoon draws Liquid Glass.
/// With Reduce Transparency on, Lagoon falls back to a solid ground-tinted surface (DESIGN.md §6).
struct ThemedSurface<S: Shape>: ViewModifier {
    @Environment(\.lensTheme) private var theme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.insideGlass) private var insideGlass
    let shape: S
    let classicFill: Color
    let strong: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if !theme.isGlass {
            content.background(classicFill, in: shape)
        } else if insideGlass {
            content.background(strong ? Lagoon.glassStrong : Lagoon.glass, in: shape)
        } else if reduceTransparency {
            content
                .background(strong ? Lagoon.glassStrong : Lagoon.ground, in: shape)
                .overlay(shape.stroke(Lagoon.glassBorder, lineWidth: 1))
        } else {
            content.glassEffect(strong ? .regular.tint(Lagoon.glassStrong) : .regular, in: shape)
        }
    }
}

extension View {
    /// Chrome background. `classic` is the exact fill the Classic look used before themes existed.
    /// `strong` marks a selected/raised element (Lagoon's glassStrong).
    func themedSurface<S: Shape>(_ shape: S, classic: Color, strong: Bool = false) -> some View {
        modifier(ThemedSurface(shape: shape, classicFill: classic, strong: strong))
    }
}

/// Groups nearby glass shapes so they render together in one pass (Apple's GlassEffectContainer).
/// In Classic it adds nothing.
struct ThemedGlassGroup<Content: View>: View {
    @Environment(\.lensTheme) private var theme
    var spacing: CGFloat = 8
    @ViewBuilder var content: Content

    var body: some View {
        if theme.isGlass { GlassEffectContainer(spacing: spacing) { content } } else { content }
    }
}

/// The camera window's backdrop: Classic black; Lagoon the tinted ground with ambient light.
struct ThemedBackground: View {
    @Environment(\.lensTheme) private var theme

    var body: some View {
        if theme.isGlass { LagoonBackground() } else { Color.black }
    }
}

/// Settings-style forms: Lagoon uses glass rows (LagoonForm); Classic keeps the standard grouped
/// macOS form. Apply `.themedWindow(theme)` on the window's root for the Lagoon background.
struct ThemedForm<Content: View>: View {
    @Environment(\.lensTheme) private var theme
    @ViewBuilder var content: Content

    var body: some View {
        if theme.isGlass {
            LagoonForm { content }.formStyle(.grouped)
        } else {
            Form { content }.formStyle(.grouped)
        }
    }
}

extension View {
    /// Classic forces dark mode (like the iOS camera); Lagoon leaves the system setting alone.
    @ViewBuilder
    func themedColorScheme(_ theme: LensTheme) -> some View {
        if let scheme = theme.colorScheme { self.environment(\.colorScheme, scheme) } else { self }
    }

    /// Whole-window Lagoon chrome for non-camera windows (Gallery, sheets); no-op in Classic.
    @ViewBuilder
    func themedWindow(_ theme: LensTheme) -> some View {
        if theme.isGlass { self.lagoonScreen() } else { self }
    }
}
