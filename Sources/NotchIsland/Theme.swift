import SwiftUI

/// Colors and type for the island's contents. The island itself stays black so it blends into the notch.
struct Theme {
    var text: Color
    var glow: Color?      // soft light at the bottom of the open island
    var card: Color       // background of small cards and chips
    var rounded: Bool

    static let cozy = Theme(
        text: Color(red: 0.98, green: 0.93, blue: 0.86),
        glow: Color(red: 1.0, green: 0.6, blue: 0.3),
        card: Color(red: 1.0, green: 0.86, blue: 0.72).opacity(0.08),
        rounded: true
    )
    static let classic = Theme(text: .white, glow: nil, card: .white.opacity(0.08), rounded: false)

    static func named(_ name: ThemeName) -> Theme { name == .cozy ? .cozy : .classic }
}

private struct ThemeKey: EnvironmentKey {
    static let defaultValue = Theme.cozy
}

extension EnvironmentValues {
    var theme: Theme {
        get { self[ThemeKey.self] }
        set { self[ThemeKey.self] = newValue }
    }
}

enum Greeting {
    static func text(_ date: Date = .now) -> (String, String) {
        switch Calendar.current.component(.hour, from: date) {
        case 5..<12: return ("Good morning", "sun.horizon.fill")
        case 12..<17: return ("Good afternoon", "sun.max.fill")
        case 17..<22: return ("Good evening", "cup.and.saucer.fill")
        default: return ("Cozy night", "moon.stars.fill")
        }
    }
}
