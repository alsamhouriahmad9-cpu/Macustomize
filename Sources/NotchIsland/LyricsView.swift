import SwiftUI
import AppKit

// The lyric line under the song: karaoke highlight drawn with Core Animation.

/// The line being sung right now, karaoke style: sung words in the song's color,
/// the word being sung bright and underlined, upcoming words dimmed.
struct LyricLine: View {
    let track: TrackInfo
    let accent: Color
    @EnvironmentObject var lyrics: LyricsStore
    @ObservedObject private var hover = HoverState()

    var body: some View {
        HStack(spacing: 6) {
            nudgeButton(earlier: true)
            line
            if lyrics.hasOwnFix { offsetBadge }
            nudgeButton(earlier: false)
        }
        .contentShape(Rectangle())
        .onHover { on in withAnimation(.easeOut(duration: 0.15)) { hover.on = on } }
        .contextMenu {
            Button("Lyrics earlier by 0.5 s") { lyrics.nudge(-0.5) }
            Button("Lyrics later by 0.5 s") { lyrics.nudge(0.5) }
            if lyrics.hasOwnFix {
                Button("Reset timing for this song") { lyrics.resetOffset() }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Lyrics")
    }

    /// Always-visible − / + buttons; they grow labels ("Earlier", "Later") when you point at the lyrics.
    private func nudgeButton(earlier: Bool) -> some View {
        let help = earlier ? "Show lyrics 0.2 s sooner (use when they're late)"
                           : "Show lyrics 0.2 s later (use when they're early)"
        return Button { lyrics.nudge(earlier ? -0.2 : 0.2) } label: {
            HStack(spacing: 3) {
                if !earlier && hover.on { Text("Later") }
                Image(systemName: earlier ? "minus" : "plus")
                    .font(.system(size: 9, weight: .bold))
                if earlier && hover.on { Text("Sooner") }
            }
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(hover.on ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
            .padding(.horizontal, hover.on ? 8 : 0)
            .frame(minWidth: 20, minHeight: 20)
            .background(Capsule().fill(.white.opacity(hover.on ? 0.16 : 0.08)))
            .contentShape(Capsule())
            .fixedSize()
        }
        .buttonStyle(TileStyle())
        .help(help)
        .accessibilityLabel(earlier ? "Show lyrics sooner" : "Show lyrics later")
        .accessibilityHint("Moves the lyrics by 0.2 seconds for this song")
        .accessibilityValue(offsetText)
    }

    /// The fix for this song; click to undo it.
    private var offsetBadge: some View {
        Button { lyrics.resetOffset() } label: {
            HStack(spacing: 2) {
                Text(String(format: "%+.1fs", lyrics.songOffset))
                if hover.on { Image(systemName: "arrow.counterclockwise").font(.system(size: 8, weight: .bold)) }
            }
            .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
            .foregroundStyle(accent)
            .padding(.horizontal, 6)
            .frame(height: 18)
            .background(Capsule().fill(accent.opacity(0.15)))
            .fixedSize()
        }
        .buttonStyle(TileStyle())
        .help("Timing fix for this song. Click to reset it.")
        .accessibilityLabel("Lyrics timing \(offsetText). Reset")
    }

    private var offsetText: String {
        let o = lyrics.songOffset
        if o == 0 { return "On time" }
        return String(format: "%.1f s %@", abs(o), o < 0 ? "sooner" : "later")
    }

    private var line: some View {
        // The lyric view runs itself: it gets the whole line's word timings, lights the words up with
        // one system animation and changes line on its own timer, so the rest of the island isn't
        // redrawn while you watch. Only a new song, a timing fix or a Spotify jump comes through here.
        LiveLyrics(lyrics: lyrics, track: track, accent: NSColor(accent))
            .clipped()
            .accessibilityLabel("Lyrics")
    }

    final class HoverState: ObservableObject { @Published var on = false }
}

struct LiveLyrics: NSViewRepresentable {
    let lyrics: LyricsStore
    let track: TrackInfo
    let accent: NSColor

    func makeNSView(context: Context) -> LiveLyricsView { LiveLyricsView() }
    func updateNSView(_ v: LiveLyricsView, context: Context) {
        let t = track, store = lyrics
        v.configure(store: store, playing: t.playing, accent: accent) {
            store.adjusted(t.currentPosition(at: $0) + LyricsStore.lead)
        }
    }
}

/// Shows the line being sung and sweeps the colour across it word by word, on its own clock.
final class LiveLyricsView: NSView {
    private let sweep = SweepTextView()
    private weak var store: LyricsStore?
    private var position: (Date) -> Double = { _ in 0 }
    private var playing = false
    private var accent: NSColor = .white
    private var timer: Timer?
    private var lastWidth: CGFloat = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        sweep.autoresizingMask = [.width, .height]
        sweep.frame = bounds
        addSubview(sweep)
    }
    required init?(coder: NSCoder) { fatalError() }

    func configure(store: LyricsStore, playing: Bool, accent: NSColor, position: @escaping (Date) -> Double) {
        self.store = store
        self.playing = playing
        self.accent = accent
        self.position = position
        refresh()
    }

    override func layout() {
        super.layout()
        if bounds.width != lastWidth { lastWidth = bounds.width; refresh() }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { timer?.invalidate(); timer = nil } else { refresh() }
    }

    private func refresh() {
        timer?.invalidate(); timer = nil
        guard let store, window != nil, bounds.width > 0 else { return }
        let date = Date()
        let pos = position(date)
        let now = store.now(at: pos).map { store.fitting($0, width: bounds.width) }
        guard let now, !now.instrumental, !now.words.isEmpty else {
            sweep.update(text: "\u{266A} \u{266A} \u{266A}", fraction: 1, duration: 0, lit: accent.withAlphaComponent(0.7))
            schedule(after: nextChange(store, pos: pos, partEnd: nil))
            return
        }
        let text = now.words.map(\.text).joined(separator: " ")
        guard playing else {
            sweep.update(text: text, fraction: CGFloat(store.sweep(now)), duration: 0, lit: accent)
            return
        }
        // Where the sweep should be at each moment of this line: each word lights up within 0.2 s of
        // being sung, gliding from the one before, then holds until the next word starts.
        var frames: [(t: Double, f: CGFloat)] = []
        let first = max(now.current, 0)
        for i in first..<now.words.count {
            let w = now.words[i]
            let lit = CGFloat(store.sweep(LyricsStore.Now(words: now.words, current: i, progress: 1, instrumental: false)))
            if i == now.current {
                frames.append((min(0.2, max(0.05, w.end - pos)), lit))
            } else {
                let from = CGFloat(store.sweep(LyricsStore.Now(words: now.words, current: i, progress: 0, instrumental: false)))
                let s = w.start - pos
                frames.append((s, from))
                frames.append((s + min(0.2, max(0.05, w.end - w.start)), lit))
            }
        }
        sweep.play(text: text, frames: frames, lit: accent)
        schedule(after: nextChange(store, pos: pos, partEnd: now.words.last?.end))
    }

    /// Seconds until the text on screen should change: the next line, or the next part of a long line.
    private func nextChange(_ store: LyricsStore, pos: Double, partEnd: Double?) -> Double {
        let next = store.boundaries(from: pos).first { $0 > pos + 0.01 && $0 >= (partEnd ?? -.infinity) - 0.01 }
        return min(5, max(0.05, (next ?? pos + 5) - pos)) // and every 5 s anyway, as a safety net
    }

    private func schedule(after seconds: Double) {
        guard playing else { return }
        let t = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        t.tolerance = 0.01
        timer = t
    }
}

/// The line itself: dim text with the song's colour swept across it by Core Animation, run by
/// macOS rather than the app. Sweeps right-to-left for Arabic/Hebrew.
final class SweepTextView: NSView {
    private let dim = CATextLayer()
    private let bright = CATextLayer()
    private let mask = CAGradientLayer()
    private var text = ""
    private var fraction: CGFloat = 0
    private var rtl = false
    private var textWidth: CGFloat = 0
    private let edge: CGFloat = 14

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        for t in [dim, bright] {
            t.alignmentMode = .left
            t.truncationMode = .end
            t.isWrapped = false
            t.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull()]
            layer?.addSublayer(t)
        }
        mask.startPoint = CGPoint(x: 0, y: 0.5)
        mask.endPoint = CGPoint(x: 1, y: 0.5)
        mask.actions = ["position": NSNull(), "bounds": NSNull()]
        bright.mask = mask
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? 2
        dim.contentsScale = scale; bright.contentsScale = scale
    }

    override func layout() {
        super.layout()
        relayout()
    }

    func update(text newText: String, fraction f: CGFloat, duration: Double, lit: NSColor) {
        if newText != text {
            // slide the new line up into place (run by macOS, not the app)
            if !text.isEmpty, let layer {
                let slide = CATransition()
                slide.type = .push
                slide.subtype = .fromBottom
                slide.duration = 0.3
                slide.timingFunction = CAMediaTimingFunction(name: .easeOut)
                layer.add(slide, forKey: "line")
            }
            text = newText
            rtl = newText.unicodeScalars.contains { (0x0590...0x08FF).contains($0.value) || (0xFB1D...0xFEFF).contains($0.value) }
            fraction = f
            relayout(lit: lit)
            setMask(f, duration: 0)
            return
        }
        if (bright.foregroundColor.map { NSColor(cgColor: $0) } ?? nil) != lit { relayout(lit: lit) }
        guard abs(f - fraction) > 0.001 else { return }
        fraction = f
        setMask(f, duration: duration)
    }

    /// Shows `text` and runs the whole sweep as one animation: `frames` are (seconds from now, amount lit).
    func play(text newText: String, frames: [(t: Double, f: CGFloat)], lit: NSColor) {
        let startF = newText == text ? ((mask.presentation()?.position).map(fractionAt) ?? fraction) : 0
        update(text: newText, fraction: startF, duration: 0, lit: lit)
        var times: [Double] = [0], values: [CGFloat] = [startF]
        for fr in frames where fr.t > (times.last ?? 0) + 0.001 {
            times.append(fr.t); values.append(fr.f)
        }
        let end = values.last ?? startF
        fraction = end
        CATransaction.begin(); CATransaction.setDisableActions(true)
        mask.removeAnimation(forKey: "sweep")
        mask.position = maskPosition(end)
        CATransaction.commit()
        guard let total = times.last, total > 0.01 else { return }
        let anim = CAKeyframeAnimation(keyPath: "position")
        anim.values = values.map { NSValue(point: maskPosition($0)) }
        anim.keyTimes = times.map { NSNumber(value: $0 / total) }
        anim.duration = total
        anim.calculationMode = .linear
        mask.add(anim, forKey: "sweep")
    }

    /// The amount lit (0…1) for a mask position: the inverse of maskPosition.
    private func fractionAt(_ p: CGPoint) -> CGFloat {
        let w = textWidth, mw = 2 * w + edge
        guard w > 0 else { return 0 }
        let x = p.x - mw / 2
        return max(0, min(1, rtl ? (-x - edge / 2) / w : (x + w + edge / 2) / w))
    }

    private func relayout(lit: NSColor? = nil) {
        let W = bounds.width, H = bounds.height
        guard W > 0 else { return }
        var size: CGFloat = 13
        func attr(_ c: NSColor) -> NSAttributedString {
            let p = NSMutableParagraphStyle()
            p.baseWritingDirection = rtl ? .rightToLeft : .leftToRight
            p.lineBreakMode = .byTruncatingTail
            return NSAttributedString(string: text, attributes: [
                .font: NSFont.systemFont(ofSize: size, weight: .semibold),
                .foregroundColor: c, .paragraphStyle: p])
        }
        // shrink a little to fit, like the old line did, then truncate
        var w = attr(.white).size().width
        if w > W { size = max(13 * 0.7, 13 * W / w); w = attr(.white).size().width }
        textWidth = min(W, ceil(w))
        let litColor = lit ?? (bright.foregroundColor.flatMap { NSColor(cgColor: $0) } ?? .white)
        dim.string = attr(NSColor.white.withAlphaComponent(0.38))
        bright.string = attr(litColor)
        bright.foregroundColor = litColor.cgColor
        let lineH = ceil(NSFont.systemFont(ofSize: size, weight: .semibold).boundingRectForFont.height)
        let frame = CGRect(x: (W - textWidth) / 2, y: (H - lineH) / 2 - 1, width: textWidth, height: lineH)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        dim.frame = frame; bright.frame = frame
        let mw = 2 * textWidth + edge
        mask.bounds = CGRect(x: 0, y: 0, width: mw, height: lineH)
        let a = NSNumber(value: Double(textWidth / mw)), b = NSNumber(value: Double((textWidth + edge) / mw))
        mask.locations = [0, a, b, 1]
        let on = NSColor.white.cgColor, off = NSColor.clear.cgColor
        mask.colors = rtl ? [off, off, on, on] : [on, on, off, off]
        mask.removeAllAnimations()
        mask.position = maskPosition(fraction)
        CATransaction.commit()
    }

    /// Mask centre for a given amount sung (0…1).
    private func maskPosition(_ f: CGFloat) -> CGPoint {
        let w = textWidth, mw = 2 * w + edge
        // LTR: soft edge sits at w·f from the left. RTL: at w·(1−f).
        let x = rtl ? -w * f - edge / 2 : w * f - w - edge / 2
        return CGPoint(x: x + mw / 2, y: mask.bounds.height / 2)
    }

    private func setMask(_ f: CGFloat, duration: Double) {
        let to = maskPosition(f)
        let from = (mask.presentation()?.position) ?? mask.position
        CATransaction.begin(); CATransaction.setDisableActions(true)
        mask.removeAnimation(forKey: "sweep")
        mask.position = to
        CATransaction.commit()
        guard duration > 0.01 else { return }
        let anim = CABasicAnimation(keyPath: "position")
        anim.fromValue = NSValue(point: from)
        anim.toValue = NSValue(point: to)
        anim.duration = duration
        anim.timingFunction = CAMediaTimingFunction(name: .linear)
        mask.add(anim, forKey: "sweep")
    }
}
