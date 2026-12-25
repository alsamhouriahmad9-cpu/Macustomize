import SwiftUI

/// Colors and type for the island's contents. The island itself stays black so it blends into the notch.
struct Theme {
    var text: Color
    var glow: Color?      // soft light at the bottom of the open island
    var card: Color       // background of small cards and chips
    var rounded: Bool
    var neon = false
    var led = false // the light comes from the song or your glow color, so the trackpad controls use it too
    var aura: [Color] = [] // Neon: the light around the island, from the song or your glow color

    static let cozy = Theme(
        text: Color(red: 0.98, green: 0.93, blue: 0.86),
        glow: Color(red: 1.0, green: 0.6, blue: 0.3),
        card: Color(red: 1.0, green: 0.86, blue: 0.72).opacity(0.08),
        rounded: true
    )
    static let classic = Theme(text: .white, glow: nil, card: .white.opacity(0.08), rounded: false)

    static let neon = Theme(text: .white, glow: Color(red: 0.4, green: 0.35, blue: 1), card: .white.opacity(0.08),
                            rounded: true, neon: true, aura: Color.neonTrio)

    static func named(_ name: ThemeName) -> Theme {
        switch name {
        case .neon: return .neon
        case .cozy: return .cozy
        case .classic: return .classic
        }
    }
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
