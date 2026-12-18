import SwiftUI
import AppKit

// The little sound bars that pulse to the song's tempo (Core Animation, no listening).

struct MusicBars: View {
    let playing: Bool
    let color: Color
    var fps: Double? = 30 // nil: still bars, to save battery
    @ObservedObject private var beat = BeatClock.shared

    var body: some View {
        // Drawn with Core Animation: macOS runs the motion itself, so it costs the app almost nothing.
        BarsLayerView(playing: playing, color: NSColor(color), fps: fps, period: beat.period, anchor: beat.anchor)
            .frame(width: 4 * 3 + 3 * 2.5, height: 14)
    }
}

private struct BarsLayerView: NSViewRepresentable {
    let playing: Bool
    let color: NSColor
    let fps: Double?
    let period: Double?
    let anchor: Date

    func makeNSView(context: Context) -> BarsNSView { BarsNSView() }

    func updateNSView(_ v: BarsNSView, context: Context) {
        v.configure(playing: playing, color: color, fps: fps, period: period, anchor: anchor)
    }
}

final class BarsNSView: NSView {
    private var bars: [CALayer] = []
    private var current = "" // what's animating now, so it only restarts when something changed

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        for _ in 0..<4 {
            let b = CALayer()
            b.cornerRadius = 1.5
            layer?.addSublayer(b)
            bars.append(b)
        }
    }
    required init?(coder: NSCoder) { nil }

    func configure(playing: Bool, color: NSColor, fps: Double?, period: Double?, anchor: Date) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        bars.forEach { $0.backgroundColor = color.cgColor }
        CATransaction.commit()
        let animate = playing && fps != nil && window != nil
        let state = !animate ? "still-\(playing)" : period.map { "beat-\($0)-\(anchor.timeIntervalSince1970)" } ?? "bounce"
        place(animate ? [14, 14, 14, 14] : (playing ? [7, 12, 9, 5] : [3, 3, 3, 3]))
        guard state != current else { return }
        current = state
        bars.forEach { $0.removeAllAnimations() }
        guard animate else { return }
        if let period { pulse(period: period, anchor: anchor) } else { bounce() }
    }

    /// On the beat: each bar jumps up on its beat and falls back, like a meter hit by a drum.
    private func pulse(period p: Double, anchor: Date) {
        // bar → (beats per cycle, which beat it hits on, how high, how low)
        let pattern: [(Double, Double, Double, Double)] = [(1, 0, 1.0, 0.3), (2, 0, 0.95, 0.25), (0.5, 0, 0.75, 0.35), (2, 1, 0.9, 0.25)]
        // seconds since the most recent beat, in the system's animation clock
        let sinceBeat = Date().timeIntervalSince(anchor)
        for (i, bar) in bars.enumerated() {
            let (beats, which, hi, lo) = pattern[i]
            let cycle = p * beats
            let a = CAKeyframeAnimation(keyPath: "transform.scale.y")
            a.values = [hi, lo + (hi - lo) * 0.35, lo]
            a.keyTimes = [0, 0.35, 1]
            a.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeIn)]
            a.duration = cycle
            a.repeatCount = .infinity
            let phase = (sinceBeat - which * p).truncatingRemainder(dividingBy: cycle)
            a.timeOffset = phase < 0 ? phase + cycle : phase
            a.isRemovedOnCompletion = false
            bar.add(a, forKey: "beat")
        }
    }

    /// Tempo unknown: a gentle bounce.
    private func bounce() {
        let paces: [Double] = [0.42, 0.31, 0.53, 0.37]
        let lows: [Double] = [0.3, 0.45, 0.25, 0.35]
        for (i, bar) in bars.enumerated() {
            let a = CABasicAnimation(keyPath: "transform.scale.y")
            a.fromValue = lows[i]
            a.toValue = 1.0
            a.duration = paces[i]
            a.autoreverses = true
            a.repeatCount = .infinity
            a.timeOffset = Double(i) * 0.17
            a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            bar.add(a, forKey: "bounce")
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        current = "" // re-sync when shown again
    }

    override func layout() { super.layout(); place(bars.map { $0.bounds.height }) }

    private func place(_ heights: [CGFloat]) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for (i, h) in heights.enumerated() {
            bars[i].bounds = CGRect(x: 0, y: 0, width: 3, height: max(3, h))
            bars[i].position = CGPoint(x: CGFloat(i) * 5.5 + 1.5, y: bounds.height / 2)
        }
        CATransaction.commit()
    }
}
