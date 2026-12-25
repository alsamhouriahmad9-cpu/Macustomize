import SwiftUI

// The Neon look: light around the island's edge, glassy cards and glowing controls.

extension Color {
    /// The trio of light used when no other color leads the way.
    static let neonTrio = [Color(red: 0.2, green: 0.9, blue: 1), Color(red: 0.35, green: 0.45, blue: 1), Color(red: 0.75, green: 0.35, blue: 1)]

    /// Three neighbouring neon shades of one color (an album cover's, say). Greys get the usual trio.
    static func aura(from color: Color) -> [Color] {
        guard let c = NSColor(color).usingColorSpace(.sRGB), c.saturationComponent > 0.12, c.brightnessComponent > 0.1 else { return neonTrio }
        let s = max(0.6, c.saturationComponent), b = max(0.92, c.brightnessComponent)
        return [-0.07, 0, 0.1].map { shift in
            var h = c.hueComponent + shift
            h -= h.rounded(.down)
            return Color(hue: h, saturation: s, brightness: b)
        }
    }

    /// Black or white, whichever reads better on this color.
    var ink: Color {
        guard let c = NSColor(self).usingColorSpace(.sRGB) else { return .white }
        return 0.299 * c.redComponent + 0.587 * c.greenComponent + 0.114 * c.blueComponent > 0.62 ? .black : .white
    }
}

extension Theme {
    var light: LinearGradient {
        LinearGradient(colors: aura.isEmpty ? [text, text] : aura, startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// The background of cards, chips and rows: flat in the other themes, a glassy tile with a lit rim in Neon.
struct Surface<S: InsettableShape>: View {
    let shape: S
    @Environment(\.theme) private var theme

    var body: some View {
        if theme.neon {
            shape.fill(LinearGradient(colors: [.white.opacity(0.13), .white.opacity(0.05)], startPoint: .top, endPoint: .bottom))
                .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.24), .white.opacity(0.04)], startPoint: .top, endPoint: .bottom), lineWidth: 0.8))
        } else {
            shape.fill(theme.card)
        }
    }
}

/// Settings and the welcome guide in Neon: near-black with two soft lights, always dark.
struct NeonBackdrop: ViewModifier {
    let on: Bool

    func body(content: Content) -> some View {
        content
            .background {
                if on {
                    ZStack {
                        Color(red: 0.035, green: 0.035, blue: 0.075)
                        RadialGradient(colors: [Color(red: 0.4, green: 0.25, blue: 1).opacity(0.38), .clear], center: .topTrailing, startRadius: 0, endRadius: 620)
                        RadialGradient(colors: [Color(red: 0.1, green: 0.75, blue: 1).opacity(0.2), .clear], center: .bottomLeading, startRadius: 0, endRadius: 560)
                    }
                    .ignoresSafeArea()
                }
            }
            .preferredColorScheme(on ? .dark : nil)
            .tint(on ? Color(red: 0.5, green: 0.42, blue: 1) : nil)
    }
}
