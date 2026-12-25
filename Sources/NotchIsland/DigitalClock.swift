import SwiftUI

/// When the closed notch shows the time.
enum NotchClock: String, Codable, CaseIterable {
    case off, idle, always
    var title: String { switch self { case .off: return "Off"; case .idle: return "When no music plays"; case .always: return "Always" } }
}

/// The time in glowing seven-segment digits, like an old digital clock. Redrawn once a minute.
struct DigitalClock: View {
    var height: CGFloat = 12.5
    @Environment(\.theme) private var theme

    private static let format: DateFormatter = {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("jmm") // 12 or 24 hours, as the Mac is set
        f.dateFormat = f.dateFormat.contains("H") ? "HH:mm" : "h:mm"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    var body: some View {
        TimelineView(.everyMinute) { t in
            Segments(text: Self.format.string(from: t.date), height: height, colors: theme.neon ? theme.aura : [theme.text, theme.text])
        }
    }
}

/// "SAT 26" in the same digits, to go with the clock.
struct ClockDate: View {
    var height: CGFloat = 12.5
    @Environment(\.theme) private var theme

    private static let format: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX") // the segments only know these letters
        f.dateFormat = "EEE d"
        return f
    }()

    var body: some View {
        TimelineView(.everyMinute) { t in
            Segments(text: Self.format.string(from: t.date).uppercased(), height: height,
                     colors: theme.neon ? theme.aura : [theme.text, theme.text])
        }
    }
}

/// Text on a segment display: separate little bars that light up. Letters also have slanted and middle bars.
struct Segments: View {
    let text: String
    let height: CGFloat
    let colors: [Color]

    // a top, b and c right, d bottom, e and f left, g the middle,
    // h and j slanting in from the top corners, k and m from the bottom ones, i and l down the center
    private static let lit: [Character: String] = [
        "0": "abcdef", "1": "bc", "2": "abged", "3": "abgcd", "4": "fgbc", "5": "afgcd", "6": "afgedc", "7": "abc", "8": "abcdefg", "9": "abcdfg",
        "A": "abcefg", "D": "abcdil", "E": "adefg", "F": "aefg", "H": "bcefg", "I": "adil", "M": "bcefhj", "N": "bcefhm",
        "O": "abcdef", "R": "abefgm", "S": "afgcd", "T": "ail", "U": "bcdef", "W": "bcefkm",
    ]

    /// Whole pixels, so every bar comes out equally sharp and thick.
    private static func snap(_ v: CGFloat) -> CGFloat { (v * 2).rounded() / 2 }
    private static func advance(_ c: Character, _ h: CGFloat) -> CGFloat { snap((c == ":" || c == " " ? 0.16 : 0.61) * h) }
    private var space: CGFloat { Self.snap(height * 0.17) }
    private var width: CGFloat {
        let w = text.reduce(0) { $0 + Self.advance($1, height) } + CGFloat(max(0, text.count - 1)) * space + 2
        return (w / 2).rounded(.up) * 2 - 1 < w ? (w / 2).rounded(.up) * 2 + 1 : (w / 2).rounded(.up) * 2 - 1 // odd, to center on a pixel
    }

    var body: some View {
        Canvas { ctx, size in
            let h = height, w = Self.advance("8", h), t = Self.snap(h * 0.12), r = t / 2, mid = h / 2
            let line = StrokeStyle(lineWidth: t, lineCap: .round)
            var on = Path(), x: CGFloat = 1
            for ch in text {
                defer { x += Self.advance(ch, h) + space }
                if ch == ":" {
                    for y in [0.3, 0.7] { on.addEllipse(in: CGRect(x: x, y: 4 + h * y - t * 0.6, width: t * 1.2, height: t * 1.2)) }
                    continue
                }
                guard let bars = Self.lit[ch] else { continue }
                // Each bar from end to end; the gaps leave the lines apart.
                let left = r, right = w - r, top = r, bottom = h - r, c = w / 2
                let g = t * 0.71 + 0.28 // the bars' round ends stay about 0.4 points apart
                // A bar stops short only where another one meets it; otherwise it reaches the very edge,
                // so every letter and number is exactly as tall and wide as the next.
                func room(_ next: Character) -> CGFloat { bars.contains(next) ? g : 0 }
                let ends: [Character: (CGPoint, CGPoint)] = [
                    "a": (.init(x: left + room("f"), y: top), .init(x: right - room("b"), y: top)),
                    "d": (.init(x: left + room("e"), y: bottom), .init(x: right - room("c"), y: bottom)),
                    "f": (.init(x: left, y: top + room("a")), .init(x: left, y: mid - g)),
                    "b": (.init(x: right, y: top + room("a")), .init(x: right, y: mid - g)),
                    "e": (.init(x: left, y: mid + g), .init(x: left, y: bottom - room("d"))),
                    "c": (.init(x: right, y: mid + g), .init(x: right, y: bottom - room("d"))),
                    "i": (.init(x: c, y: top + g * 1.3), .init(x: c, y: mid - g * 0.7)),
                    "l": (.init(x: c, y: mid + g * 0.7), .init(x: c, y: bottom - (bars.contains("d") ? g * 1.3 : 0))),
                    "h": (.init(x: left + g, y: top + g), .init(x: c - r * 0.3, y: mid - g * 0.6)),
                    "j": (.init(x: right - g, y: top + g), .init(x: c + r * 0.3, y: mid - g * 0.6)),
                    "k": (.init(x: left + g, y: bottom - g), .init(x: c - r * 0.3, y: mid + g * 0.6)),
                    "m": (bars.contains("c") ? .init(x: right - g, y: bottom - g) : .init(x: right, y: bottom), .init(x: c + r * 0.3, y: mid + g * 0.6)),
                ]
                func bar(_ from: CGPoint, _ to: CGPoint) {
                    var p = Path()
                    p.move(to: CGPoint(x: from.x + x, y: from.y + 4))
                    p.addLine(to: CGPoint(x: to.x + x, y: to.y + 4))
                    on.addPath(p.strokedPath(line))
                }
                for (name, e) in ends where bars.contains(name) { bar(e.0, e.1) }
                if bars.contains("g") {
                    let l = bars.contains("e") || bars.contains("f") ? g : 0, r = bars.contains("b") || bars.contains("c") ? g : 0
                    bar(.init(x: left + l, y: mid), .init(x: right - r, y: mid))
                }
            }
            let light = GraphicsContext.Shading.linearGradient(Gradient(colors: colors), startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0))
            ctx.drawLayer { glow in
                glow.addFilter(.blur(radius: 3))
                glow.opacity = 0.75
                glow.fill(on, with: light)
            }
            ctx.fill(on, with: light)
            ctx.fill(on, with: .color(.white.opacity(0.25)))
        }
        .frame(width: width, height: height + 8.5)
        .accessibilityElement()
        .accessibilityLabel(text)
    }
}
