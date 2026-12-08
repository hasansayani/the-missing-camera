import AppKit
import SwiftUI
import Testing
@testable import Lens

/// Resolves a (possibly light/dark-dynamic) colour to sRGB components in one appearance.
@MainActor
private func rgba(_ color: Color, dark: Bool) -> (r: Double, g: Double, b: Double, a: Double) {
    let ns = NSColor(color)
    var out = (r: 0.0, g: 0.0, b: 0.0, a: 0.0)
    NSAppearance(named: dark ? .darkAqua : .aqua)!.performAsCurrentDrawingAppearance {
        let c = ns.usingColorSpace(.sRGB)!
        out = (c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent)
    }
    return out
}

/// WCAG 2.x contrast ratio between two opaque colours.
@MainActor
private func contrast(_ a: Color, _ b: Color, dark: Bool) -> Double {
    func luminance(_ c: (r: Double, g: Double, b: Double, a: Double)) -> Double {
        func channel(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * channel(c.r) + 0.7152 * channel(c.g) + 0.0722 * channel(c.b)
    }
    let (l1, l2) = (luminance(rgba(a, dark: dark)), luminance(rgba(b, dark: dark)))
    return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
}

@Suite("Appearance")
@MainActor
struct ThemeTests {
    @Test func classicIsTheDefaultSoNothingChangesUnlessChosen() {
        #expect(Preferences().appearance == .classic)
        #expect(EnvironmentValues().lensTheme.appearance == .classic)
    }

    @Test func classicKeepsTheOriginalColours() {
        let t = LensTheme.classic
        #expect(t.text == .white && t.highlight == .yellow && t.accentFill == .yellow)
        #expect(t.onAccent == .black && t.shutterRing == .white && t.photoShutterFill == .white)
        #expect(t.colorScheme == .dark && !t.isGlass)
    }

    @Test func lagoonFollowsTheSystemAppearance() {
        let t = LensTheme(appearance: .lagoonGlass)
        #expect(t.isGlass && t.colorScheme == nil)
        #expect(t.highlight == Lagoon.accentInk)   // accent-coloured text always uses accentInk
    }

    @Test func appearanceSurvivesSaveAndLoad() {
        let name = "LensTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        var prefs = Preferences()
        prefs.appearance = .lagoonGlass
        prefs.save(to: defaults)
        #expect(Preferences.load(from: defaults).appearance == .lagoonGlass)
    }

    @Test func prefsSavedBeforeThemesExistedLoadAsClassic() throws {
        let name = "LensTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(try JSONSerialization.data(withJSONObject: ["mode": "photo"]), forKey: "preferences.v1")
        #expect(Preferences.load(from: defaults).appearance == .classic)
    }

    @Test func lagoonColoursChangeWithLightAndDark() {
        let light = rgba(Lagoon.ground, dark: false), dark = rgba(Lagoon.ground, dark: true)
        #expect(abs(light.r - 0xDF / 255.0) < 0.005 && abs(light.g - 0xF5 / 255.0) < 0.005)   // #DFF5F0
        #expect(abs(dark.g - 0x19 / 255.0) < 0.005 && abs(dark.b - 0x1A / 255.0) < 0.005)     // #04191A
        #expect(abs(rgba(Lagoon.glassStrong, dark: false).a - 0.74) < 0.01)
        #expect(abs(rgba(Lagoon.glassStrong, dark: true).a - 0.13) < 0.01)
    }

    /// DESIGN.md: every text pairing passes WCAG AA (4.5:1), in light and dark.
    @Test(arguments: [false, true])
    func lagoonTextMeetsWCAGAA(dark: Bool) {
        #expect(contrast(Lagoon.text, Lagoon.ground, dark: dark) >= 4.5)
        #expect(contrast(Lagoon.textSecondary, Lagoon.ground, dark: dark) >= 4.5)
        #expect(contrast(Lagoon.accentInk, Lagoon.ground, dark: dark) >= 4.5)
        #expect(contrast(Lagoon.onAccent, Lagoon.accent, dark: dark) >= 4.5)
    }

    /// The reason accentInk exists: the bright accent is too light for text on the light ground.
    @Test func brightAccentIsNotATextColourInLightMode() {
        #expect(contrast(Lagoon.accent, Lagoon.ground, dark: false) < 4.5)
    }
}
