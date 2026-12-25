import SwiftUI

/// A shape you draw on the trackpad and the app it opens.
struct Doodle: Codable, Equatable, Identifiable {
    var id = UUID()
    var app: String // the app's path
    var strokes: [[CGPoint]] = [] // empty until you've drawn it

    var name: String { ((app as NSString).lastPathComponent as NSString).deletingPathExtension }
    @MainActor var icon: NSImage { AppIcon.of(URL(fileURLWithPath: app)) }
}

/// The drawing being recorded in Settings, if any.
@MainActor
final class DoodleLesson: ObservableObject {
    static let shared = DoodleLesson()
    @Published var learning: UUID?
    @Published var problem: String?
}

/// Tells drawings apart by comparing them as clouds of points (the "$P" method) and
/// which way the line runs at each, so the order and
/// direction of the strokes don't matter, nor do size and place. Which way up it is does.
enum DoodleMatcher {
    private static let count = 40
    private struct Point { var at: CGPoint; var angle: Double } // the line's angle, 0..<π: up and down are the same
    /// How much a line running the wrong way counts, next to a point in the wrong place.
    private static let slant = 0.8
    /// How far apart two drawings may be, on average, as a share of their size.
    static let limit = 0.28

    static func best(_ strokes: [[CGPoint]], in all: [Doodle]) -> Doodle? {
        let mine = cloud(strokes)
        guard !mine.isEmpty else { return nil }
        let close = all.filter { !$0.strokes.isEmpty }
            .map { (doodle: $0, distance: distance(mine, cloud($0.strokes))) }
            .sorted { $0.distance < $1.distance }
        guard let first = close.first, first.distance < limit else { return nil }
        // Too close to call: better to ask again than to open the wrong app.
        if close.count > 1, close[1].distance < first.distance * 1.05 { return nil }
        return first.doodle
    }

    /// Another drawing this one would be mixed up with.
    static func twin(of strokes: [[CGPoint]], in all: [Doodle]) -> Doodle? {
        all.first { !$0.strokes.isEmpty && distance(strokes, $0.strokes) < 0.15 }
    }

    static func distance(_ a: [[CGPoint]], _ b: [[CGPoint]]) -> Double { distance(cloud(a), cloud(b)) }

    /// Just enough points to keep the shape, for saving.
    static func compact(_ strokes: [[CGPoint]]) -> [[CGPoint]] {
        strokes.map { s in
            var kept: [CGPoint] = []
            for p in s where kept.last.map({ hypot(p.x - $0.x, p.y - $0.y) > 0.025 }) ?? true {
                kept.append(CGPoint(x: (p.x * 1000).rounded() / 1000, y: (p.y * 1000).rounded() / 1000))
            }
            return kept
        }
    }

    /// Evenly spaced points along the strokes, scaled to size 1 around their middle.
    private static func cloud(_ strokes: [[CGPoint]]) -> [Point] {
        var length = 0.0
        for s in strokes { for (a, b) in zip(s, s.dropFirst()) { length += hypot(b.x - a.x, b.y - a.y) } }
        guard length > 0 else { return [] }
        let step = length / Double(count - 1)
        var out: [CGPoint] = [], since = step // so the very first point counts
        for s in strokes {
            for (a, b) in zip(s, s.dropFirst()) {
                let d = hypot(b.x - a.x, b.y - a.y)
                guard d > 0 else { continue }
                var at = step - since
                while at <= d, out.count < count {
                    out.append(CGPoint(x: a.x + (b.x - a.x) * at / d, y: a.y + (b.y - a.y) * at / d))
                    at += step
                }
                since = d - (at - step)
            }
        }
        while out.count < count, let last = strokes.last(where: { !$0.isEmpty })?.last { out.append(last) }
        let xs = out.map(\.x), ys = out.map(\.y)
        let size = max(xs.max()! - xs.min()!, ys.max()! - ys.min()!, 0.0001)
        let mx = xs.reduce(0, +) / Double(count), my = ys.reduce(0, +) / Double(count)
        return out.indices.map { i in
            let a = out[max(0, i - 1)], b = out[min(count - 1, i + 1)]
            var angle = atan2(b.y - a.y, b.x - a.x)
            if angle < 0 { angle += .pi }
            return Point(at: CGPoint(x: (out[i].x - mx) / size, y: (out[i].y - my) / size), angle: angle)
        }
    }

    private static func distance(_ a: [Point], _ b: [Point]) -> Double {
        guard a.count == count, b.count == count else { return .infinity }
        return stride(from: 0, to: count, by: 4).map { min(match(a, b, from: $0), match(b, a, from: $0)) }.min()!
    }

    /// Pairs each point with the nearest one that's still free; the first pairs count the most.
    private static func match(_ a: [Point], _ b: [Point], from start: Int) -> Double {
        var free = Array(0..<count), sum = 0.0, weights = 0.0
        for k in 0..<count {
            let p = a[(start + k) % count]
            var best = Double.infinity, at = 0
            for (n, j) in free.enumerated() {
                let turn = abs(p.angle - b[j].angle)
                let d = hypot(p.at.x - b[j].at.x, p.at.y - b[j].at.y) + slant * min(turn, .pi - turn) / (.pi / 2)
                if d < best { best = d; at = n }
            }
            free.remove(at: at)
            let w = 1 - Double(k) / Double(count)
            sum += w * best
            weights += w
        }
        return sum / weights
    }
}

/// A drawing as a glowing line: where it is on the trackpad, or fitted to the space.
struct DoodleInk: View {
    let strokes: [[CGPoint]]
    var fit = false
    var width: CGFloat = 4
    var colors = Color.neonTrio
    /// The trackpad's width when its height is 1.
    static let aspect: CGFloat = 1.6

    var body: some View {
        Canvas { ctx, size in
            let all = strokes.flatMap { $0 }
            guard let first = all.first else { return }
            var scale = size.height, dx: CGFloat = (size.width - Self.aspect * size.height) / 2, dy: CGFloat = 0
            if fit {
                let box = all.reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
                let pad = width * 2
                scale = min((size.width - 2 * pad) / max(box.width, 0.01), (size.height - 2 * pad) / max(box.height, 0.01))
                dx = size.width / 2 - box.midX * scale
                dy = size.height / 2 - box.midY * scale
            }
            var path = Path()
            for s in strokes where !s.isEmpty {
                let pts = s.map { CGPoint(x: $0.x * scale + dx, y: $0.y * scale + dy) }
                path.move(to: pts[0])
                if pts.count < 3 { path.addLine(to: pts.last!) } else {
                    for i in 1..<(pts.count - 1) { // rounded through the midpoints
                        path.addQuadCurve(to: CGPoint(x: (pts[i].x + pts[i + 1].x) / 2, y: (pts[i].y + pts[i + 1].y) / 2), control: pts[i])
                    }
                    path.addLine(to: pts.last!)
                }
            }
            let line = StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
            let light = GraphicsContext.Shading.linearGradient(Gradient(colors: colors), startPoint: .zero, endPoint: CGPoint(x: size.width, y: size.height))
            ctx.drawLayer { glow in
                glow.addFilter(.blur(radius: width * 1.4))
                glow.stroke(path, with: light, style: line)
            }
            ctx.stroke(path, with: light, style: line)
            ctx.stroke(path, with: .color(.white.opacity(0.55)), style: StrokeStyle(lineWidth: width * 0.3, lineCap: .round, lineJoin: .round))
        }
    }
}
