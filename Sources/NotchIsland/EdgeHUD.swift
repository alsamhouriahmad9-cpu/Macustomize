import SwiftUI

/// What the notch shows while an edge is in use.
enum EdgeHUD: Equatable {
    case brightness(Int), volume(Int) // percent
    case unavailable(String)
    case buttons([EdgeTool], selected: Int, active: Set<EdgeAction>)
    case drawing([[CGPoint]], DrawingResult?) // what your finger drew, and what came of it

    enum DrawingResult: Equatable {
        case opens(Doodle), saved(Doodle)
        case unknown(String)
    }

    /// The light it gives off: the song's in Neon, else its own. Warnings always keep theirs.
    func colors(in theme: Theme) -> [Color] {
        switch self {
        case .unavailable, .drawing(_, .unknown): return colors
        default: return theme.neon && theme.led ? theme.aura : colors
        }
    }

    /// Its own light.
    var colors: [Color] {
        switch self {
        case .brightness: return [Color(red: 1, green: 0.86, blue: 0.45), Color(red: 1, green: 0.45, blue: 0.55), Color(red: 0.65, green: 0.35, blue: 1)]
        case .volume: return [Color(red: 0.3, green: 1, blue: 0.88), Color(red: 0.25, green: 0.6, blue: 1), Color(red: 0.6, green: 0.35, blue: 1)]
        case .unavailable: return [.white.opacity(0.35), .white.opacity(0.2)]
        case .drawing(_, .unknown): return [Color(red: 1, green: 0.6, blue: 0.35), Color(red: 1, green: 0.35, blue: 0.5)]
        case .drawing: return Color.neonTrio
        case .buttons(let t, let i, _): return t.indices.contains(i) ? t[i].action.colors : []
        }
    }
}

/// Light running around the edge of the notch, fading out toward the top of the screen.
struct EdgeAura<S: Shape>: View {
    let shape: S
    let colors: [Color]
    var fill = true
    var strength = 1.0

    var body: some View {
        let light = LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing)
        ZStack {
            if fill { shape.fill(RadialGradient(colors: [(colors.last ?? .clear).opacity(0.28), .clear], center: .bottom, startRadius: 0, endRadius: 170)) }
            shape.stroke(light, lineWidth: 5).blur(radius: 7).opacity(0.75 * strength)
            shape.stroke(light, lineWidth: 1.2).opacity(strength)
        }
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0.12), .init(color: .black, location: 0.75)],
                             startPoint: .top, endPoint: .bottom).padding(-20))
        .allowsHitTesting(false)
    }
}

struct EdgeHUDView: View {
    let hud: EdgeHUD
    let notch: CGSize
    @Environment(\.theme) private var theme
    private var light: [Color] { hud.colors(in: theme) }
    /// How far it grows below the notch, and on each side of it.
    static func drop(_ hud: EdgeHUD) -> CGFloat { if case .drawing = hud { return 132 } else { return 70 } }
    static func side(_ hud: EdgeHUD, notch: CGFloat) -> CGFloat {
        guard case .buttons(let tools, _, _) = hud else { return 78 }
        return max(78, (CGFloat(tools.count) * 56 + 36 - notch) / 2) // room for every tool
    }

    var body: some View {
        Group {
            switch hud {
            case .brightness(let p): level(p, icon: p == 0 ? "sun.min" : "sun.max.fill", name: "Brightness")
            case .volume(let p):
                level(p, icon: p == 0 ? "speaker.slash.fill" : p < 34 ? "speaker.wave.1.fill" : p < 67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill", name: "Volume")
            case .unavailable(let why):
                Text(why).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.7))
                    .padding(.top, notch.height).frame(maxHeight: .infinity)
            case .buttons(let tools, let selected, let active): buttons(tools, selected, active)
            case .drawing(let strokes, let result): drawing(strokes, result)
            }
        }
    }

    // MARK: Drawing

    private func drawing(_ strokes: [[CGPoint]], _ result: EdgeHUD.DrawingResult?) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 14) {
                DoodleInk(strokes: strokes, fit: result != nil, width: result == nil ? 4 : 3.5, colors: theme.neon && theme.led ? theme.aura : Color.neonTrio)
                    .frame(width: result == nil ? 146 : 84, height: result == nil ? 91 : 80)
                    .background { if result == nil { DotGrid() } }
                if case .opens(let d) = result { arrow; icon(d) }
                if case .saved(let d) = result { arrow; icon(d) }
            }
            .frame(height: 94)
            Text(caption(result))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.85))
                .lineLimit(1)
        }
        .padding(.top, notch.height + 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(caption(result))
    }

    private var arrow: some View {
        Image(systemName: "arrow.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white.opacity(0.4))
    }

    private func icon(_ d: Doodle) -> some View {
        Image(nsImage: d.icon).resizable().interpolation(.high).frame(width: 58, height: 58)
            .shadow(color: (light.dropFirst().first ?? .clear).opacity(0.9), radius: 12)
    }

    private func caption(_ result: EdgeHUD.DrawingResult?) -> String {
        switch result {
        case .none: return "Let go of the key when you're done"
        case .opens(let d): return "Opening \(d.name)"
        case .saved(let d): return "Saved. Draw this to open \(d.name)"
        case .unknown(let why): return why
        }
    }

    /// A faint grid of lights standing for the trackpad.
    private struct DotGrid: View {
        var body: some View {
            Canvas { ctx, size in
                var dots = Path()
                for x in stride(from: 2.0, to: size.width, by: 12) {
                    for y in stride(from: 3.5, to: size.height, by: 12) { dots.addEllipse(in: CGRect(x: x, y: y, width: 1.5, height: 1.5)) }
                }
                ctx.fill(dots, with: .color(.white.opacity(0.16)))
            }
        }
    }

    // MARK: Sliders

    private func level(_ percent: Int, icon: String, name: String) -> some View {
        VStack(spacing: 0) {
            // Beside the camera: what it is, and how much.
            HStack {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(LinearGradient(colors: light, startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 26, alignment: .leading)
                Spacer()
                Text("\(percent)")
                    .font(.system(size: 19, weight: .light, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
            }
            .frame(height: notch.height)
            Ticks(percent: percent, colors: light)
                .frame(height: 34)
                .padding(.top, 8)
            Text(name.uppercased())
                .font(.system(size: 8, weight: .semibold)).kerning(2.4)
                .foregroundStyle(.white.opacity(0.45))
                .padding(.top, 5)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name), \(percent) percent")
    }

    /// A row of thin lights: lit up to the level, rising like a wave where your finger is.
    private struct Ticks: View {
        let percent: Int
        let colors: [Color]

        var body: some View {
            Canvas { ctx, size in
                let n = 51
                let gap = (size.width - 3) / CGFloat(n - 1)
                let head = CGFloat(percent) / 100
                var lit = Path(), dim = Path()
                for i in 0..<n {
                    let at = CGFloat(i) / CGFloat(n - 1)
                    let near = exp(-pow((at - head) / 0.055, 2))
                    let h = 9 + (size.height - 9) * near
                    let bar = Path(roundedRect: CGRect(x: CGFloat(i) * gap, y: (size.height - h) / 2, width: 3, height: h), cornerRadius: 1.5)
                    if at <= head + 0.001, percent > 0 { lit.addPath(bar) } else { dim.addPath(bar) }
                }
                ctx.fill(dim, with: .color(.white.opacity(0.16)))
                let light = GraphicsContext.Shading.linearGradient(Gradient(colors: colors), startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0))
                ctx.drawLayer { glow in
                    glow.addFilter(.blur(radius: 5))
                    glow.opacity = 0.8
                    glow.fill(lit, with: light)
                }
                ctx.fill(lit, with: light)
            }
        }
    }

    // MARK: Buttons

    private func buttons(_ tools: [EdgeTool], _ selected: Int, _ active: Set<EdgeAction>) -> some View {
        VStack(spacing: 7) {
            HStack(spacing: 8) {
                ForEach(Array(tools.enumerated()), id: \.offset) { i, tool in
                    tile(tool, on: i == selected, active: active.contains(tool.action))
                }
            }
            Text(tools.indices.contains(selected) ? name(tools[selected], active) : "")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.85))
                .lineLimit(1)
        }
        .padding(.top, notch.height + 5)
        .padding(.horizontal, 18)
        .frame(maxHeight: .infinity, alignment: .top)
        .animation(.spring(response: 0.25, dampingFraction: 0.7), value: selected)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tools.indices.contains(selected) ? name(tools[selected], active) : "")
    }

    private func name(_ tool: EdgeTool, _ active: Set<EdgeAction>) -> String {
        guard active.contains(tool.action) else { return tool.title }
        return tool.action == .record ? "Stop recording" : "Let the Mac sleep"
    }

    private func tile(_ tool: EdgeTool, on: Bool, active: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let shades = theme.neon && theme.led ? theme.aura : tool.action.colors
        let light = LinearGradient(colors: shades, startPoint: .topLeading, endPoint: .bottomTrailing)
        return Group {
            if let icon = tool.appIcon {
                Image(nsImage: icon).resizable().frame(width: 26, height: 26)
            } else {
                Image(systemName: active && tool.action == .record ? "stop.fill" : tool.action.icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(on ? AnyShapeStyle(theme.led ? (shades.dropFirst().first ?? .black).ink : .white) : AnyShapeStyle(light))
            }
        }
        .frame(maxWidth: .infinity).frame(height: 36)
        .background {
            if on {
                shape.fill(light).shadow(color: (shades.last ?? .clear).opacity(0.9), radius: 9)
            } else {
                shape.fill(LinearGradient(colors: [.white.opacity(0.13), .white.opacity(0.04)], startPoint: .top, endPoint: .bottom))
            }
        }
        .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(on ? 0.6 : 0.22), .white.opacity(0.04)],
                                                   startPoint: .top, endPoint: .bottom), lineWidth: 0.8))
        .overlay(alignment: .topTrailing) {
            if active { Circle().fill(tool.action.colors[0]).frame(width: 5, height: 5).padding(5) }
        }
        .scaleEffect(on ? 1.06 : 1)
    }
}
