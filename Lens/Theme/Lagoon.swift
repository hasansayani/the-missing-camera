import SwiftUI
import AppKit

/// Lagoon Glass design tokens. See DESIGN.md.
enum Lagoon {
    static let ground = Color(light: 0xDFF5F0, dark: 0x04191A)
    static let text = Color(light: 0x062421, dark: 0xE8FBF7)
    static let textSecondary = Color(light: 0x2F5652, dark: 0x93C2BB)
    static let accent = Color(light: 0x0FBF9F, dark: 0x2EE6C4)
    static let onAccent = Color(light: 0x032722, dark: 0x02231D)
    /// Accent-coloured text and icons (the bright accent is too light for text on the light ground).
    static let accentInk = Color(light: 0x00735F, dark: 0x2EE6C4)
    /// Glass tint over the material: white 55% light / 8% dark.
    static let glass = Color(light: 0xFFFFFF, dark: 0xFFFFFF, lightOpacity: 0.55, darkOpacity: 0.08)
    static let track = Color(light: 0x062421, dark: 0xFFFFFF, lightOpacity: 0.10, darkOpacity: 0.12)
    static let eventFill = Color(light: 0xFFFFFF, dark: 0xFFFFFF, lightOpacity: 0.5, darkOpacity: 0.08)
    static let routineStroke = Color(light: 0x062421, dark: 0xFFFFFF, lightOpacity: 0.30, darkOpacity: 0.30)
    static let warning = Color(light: 0xFFB000, dark: 0xFFC53D)

    /// Category colours: 8 defaults, then 3 extras (all kept away from the teal accent hue).
    static let areaPalette: [(light: UInt32, dark: UInt32)] = [
        (0xFF3B5C, 0xFF6B84), // Red
        (0x4F46E5, 0x8B85FF), // Indigo
        (0x65B30F, 0x9BE04A), // Green
        (0xEC4899, 0xFF6BBE), // Pink
        (0xFFB000, 0xFFC53D), // Amber
        (0xA855F7, 0xC69BFF), // Purple
        (0x1E9BF0, 0x5CC2FF), // Blue
        (0xFF6A13, 0xFF8F4D), // Orange
        (0x64748B, 0x94A3B8), // Slate
        (0x8B5E3C, 0xC49A74), // Mocha
        (0x6B7A1F, 0xB8C55A)  // Olive
    ]

    static func area(_ index: Int) -> Color {
        let pair = areaPalette[((index % areaPalette.count) + areaPalette.count) % areaPalette.count]
        return Color(light: pair.light, dark: pair.dark)
    }

    static let cornerRadius: CGFloat = 16
    static let margin: CGFloat = 18
}

extension Color {
    /// A colour that follows the window's light/dark appearance
    /// (NSColor with an appearance-based provider).
    init(light: UInt32, dark: UInt32, lightOpacity: Double = 1, darkOpacity: Double = 1) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(hex: dark, alpha: darkOpacity)
                : NSColor(hex: light, alpha: lightOpacity)
        })
    }
}

extension NSColor {
    convenience init(hex: UInt32, alpha: Double = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255,
                  alpha: alpha)
    }
}
