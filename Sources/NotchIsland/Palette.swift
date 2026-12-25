import SwiftUI

/// The neon colors for a song: the ones that stand out on its cover, or a set of its own if the cover has none.
enum Palette {
    static func of(_ cover: NSImage?, song: String) -> [Color] {
        guard let hues = cover.flatMap(standouts), let main = hues.first else { return own(song) }
        if hues.count == 1 {
            // One color all over: its neighbors keep it lively, leaning a way that depends on the song.
            let lean = seed(song) % 2 == 0 ? 1.0 : -1.0
            return [neon(main.hue - 0.09 * lean, main.saturation), neon(main.hue, main.saturation),
                    neon(main.hue + 0.14 * lean, main.saturation * 0.8)]
        }
        // Around the color wheel, starting after the widest gap, so each blends into the next.
        let around = hues.sorted { $0.hue < $1.hue }
        let gaps = around.indices.map { i in
            (i, (around[(i + 1) % around.count].hue - around[i].hue + 1).truncatingRemainder(dividingBy: 1))
        }
        let start = (gaps.max { $0.1 < $1.1 }!.0 + 1) % around.count
        var out = (around[start...] + around[..<start]).map { neon($0.hue, $0.saturation) }
        if out.count == 2 { // the main one again, lighter, in the middle
            out.insert(neon(main.hue + 0.04, main.saturation * 0.7), at: 1)
        }
        return out
    }

    private struct Standout { var hue: Double; var saturation: Double; var weight: Double }

    /// Up to four clearly different colors, strongest first; nil for a black, white or grey cover.
    private static func standouts(_ image: NSImage) -> [Standout]? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let n = 48, bins = 36
        var px = [UInt8](repeating: 0, count: n * n * 4)
        let drawn = px.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        guard drawn else { return nil }
        var weight = [Double](repeating: 0, count: bins), sat = weight, x = weight, y = weight
        for i in stride(from: 0, to: px.count, by: 4) {
            let r = Double(px[i]) / 255, g = Double(px[i + 1]) / 255, b = Double(px[i + 2]) / 255
            let hi = max(r, g, b), chroma = hi - min(r, g, b)
            guard chroma > 0.12, hi > 0.2 else { continue }
            var h = hi == r ? (g - b) / chroma : hi == g ? 2 + (b - r) / chroma : 4 + (r - g) / chroma
            h = (h / 6 + 1).truncatingRemainder(dividingBy: 1)
            let k = min(bins - 1, Int(h * Double(bins))), w = chroma * chroma // vivid spots beat large dull areas
            weight[k] += w; sat[k] += w * chroma / hi
            x[k] += w * cos(h * 2 * .pi); y[k] += w * sin(h * 2 * .pi)
        }
        guard weight.reduce(0, +) > Double(n * n) * 0.0025 else { return nil }
        var found: [Standout] = [], left = weight
        while found.count < 4, let k = left.indices.max(by: { left[$0] < left[$1] }), left[k] > (found.first?.weight ?? 0) * 0.06, left[k] > 0 {
            let h = (atan2(y[k], x[k]) / (2 * .pi) + 1).truncatingRemainder(dividingBy: 1)
            found.append(Standout(hue: h, saturation: sat[k] / weight[k], weight: weight[k]))
            for j in left.indices { // nothing within 35° of it next time
                let d = abs(j - k)
                if min(d, bins - d) <= 3 { left[j] = 0 }
            }
        }
        return found
    }

    /// Bright enough to glow. Blues are lightened a little, or they'd look dark on black.
    private static func neon(_ hue: Double, _ saturation: Double) -> Color {
        let h = hue - hue.rounded(.down)
        return Color(hue: h, saturation: min(max(0.55, saturation * 1.15), (0.58...0.78).contains(h) ? 0.72 : 0.92), brightness: 1)
    }

    /// The same song always gets the same colors.
    private static func seed(_ song: String) -> Int {
        var h = song.utf8.reduce(UInt64(5381)) { ($0 &* 33) ^ UInt64($1) }
        h = (h ^ (h >> 33)) &* 0xff51_afd7_ed55_8ccd // spreads out names that are nearly the same
        h = (h ^ (h >> 33)) &* 0xc4ce_b9fe_1a85_ec53
        return Int((h ^ (h >> 33)) % 100_003)
    }

    private static func own(_ song: String) -> [Color] {
        let s = seed(song), h = Double(s % 360) / 360, step = [0.12, 0.2, 0.33][s / 360 % 3]
        return [neon(h, 0.75), neon(h + step, 0.7), neon(h + 2 * step, 0.75)]
    }
}
