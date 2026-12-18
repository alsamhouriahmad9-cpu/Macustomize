import AVFoundation
import SwiftUI

enum AmbientSound: String, CaseIterable, Codable {
    case rain, fire, waves, brown

    var title: String {
        switch self {
        case .rain: return "Rain"
        case .fire: return "Fireplace"
        case .waves: return "Waves"
        case .brown: return "Deep hum"
        }
    }

    var icon: String {
        switch self {
        case .rain: return "cloud.rain.fill"
        case .fire: return "flame.fill"
        case .waves: return "water.waves"
        case .brown: return "wind"
        }
    }
}

/// Plays real recordings (bundled, public-domain CC0 from OpenGameArt) as seamless loops.
/// "Deep hum" is smooth brown noise made on the fly.
@MainActor
final class AmbientPlayer: ObservableObject {
    @Published private(set) var current: AmbientSound?
    var startedByFocus = false

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var buffers: [AmbientSound: AVAudioPCMBuffer] = [:]
    private var gain: Float = 0.5
    private var level: Float = 0
    private var fadeTimer: Timer?
    private var connected = false
    private static let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!

    var volume: Double {
        get { Double(gain) }
        set { gain = Float(newValue); if fadeTimer == nil { player.volume = level * gain } }
    }

    func toggle(_ s: AmbientSound) {
        if current == s { stop() } else { play(s) }
        startedByFocus = false
    }

    func play(_ s: AmbientSound) {
        guard let buffer = buffer(for: s) else { return }
        if !connected {
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: Self.format)
            connected = true
        }
        if !engine.isRunning {
            do { try engine.start() } catch { NSLog("Ambient sound error: \(error)"); return }
        }
        let switching = current != nil && current != s
        current = s
        if switching {
            // fade out the old one, then start the new one
            fade(to: 0, over: 0.6) { [weak self] in self?.start(buffer) }
        } else {
            start(buffer)
        }
    }

    private func start(_ buffer: AVAudioPCMBuffer) {
        player.stop()
        level = 0
        player.volume = 0
        player.scheduleBuffer(buffer, at: nil, options: .loops)
        player.play()
        fade(to: 1, over: 1.5)
    }

    func stop() {
        current = nil
        fade(to: 0, over: 1.2) { [weak self] in
            guard let self, self.current == nil else { return }
            self.player.stop()
            self.engine.pause()
            self.buffers.removeAll() // free the memory while silent
        }
    }

    private func fade(to target: Float, over seconds: Double, then done: (() -> Void)? = nil) {
        fadeTimer?.invalidate()
        let from = level, steps = max(1, Int(seconds * 30))
        var i = 0
        fadeTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self else { t.invalidate(); return }
                i += 1
                let x = Float(i) / Float(steps)
                let eased = x * x * (3 - 2 * x)
                self.level = from + (target - from) * eased
                self.player.volume = self.level * self.gain
                if i >= steps {
                    t.invalidate()
                    self.fadeTimer = nil
                    done?()
                }
            }
        }
    }

    private func buffer(for s: AmbientSound) -> AVAudioPCMBuffer? {
        if let b = buffers[s] { return b }
        let b = s == .brown ? Self.brownNoise() : Self.load(s.rawValue)
        buffers[s] = b
        return b
    }

    private static func load(_ name: String) -> AVAudioPCMBuffer? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "m4a", subdirectory: "Sounds")
                ?? Bundle.main.url(forResource: name, withExtension: "m4a"),
              let file = try? AVAudioFile(forReading: url) else {
            NSLog("Ambient sound missing: \(name)")
            return nil
        }
        let decoded = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        guard (try? file.read(into: decoded)) != nil else { return nil }
        if decoded.format == format { return decoded }
        guard let conv = AVAudioConverter(from: decoded.format, to: format) else { return nil }
        let ratio = format.sampleRate / decoded.format.sampleRate
        let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(Double(decoded.frameLength) * ratio) + 1024)!
        var fed = false
        _ = conv.convert(to: out, error: nil) { _, status in
            if fed { status.pointee = .endOfStream; return nil }
            fed = true
            status.pointee = .haveData
            return decoded
        }
        return out
    }

    /// 20 seconds of soft brown noise with its ends blended so it loops smoothly.
    private static func brownNoise() -> AVAudioPCMBuffer {
        let rate = format.sampleRate, n = Int(rate * 20), f = Int(rate * 2)
        let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n))!
        buf.frameLength = AVAudioFrameCount(n)
        for c in 0..<2 {
            var raw = [Float](repeating: 0, count: n + f)
            var brown: Float = 0, lp: Float = 0
            var g = SystemRandomNumberGenerator()
            for i in 0..<(n + f) {
                let white = Float.random(in: -1...1, using: &g)
                brown = (brown + 0.02 * white) * 0.997   // leaky integrator = brown noise
                lp += 0.15 * (brown - lp)                 // gentle low-pass, no hiss
                raw[i] = lp
            }
            let peak = raw.map(abs).max() ?? 1
            let o = buf.floatChannelData![c]
            for i in 0..<n { o[i] = raw[i] / peak * 0.8 }
            for i in 0..<f {
                let t = Float(i) / Float(f)
                o[i] = (raw[i] * sin(t * .pi / 2) + raw[n + i] * cos(t * .pi / 2)) / peak * 0.8
            }
        }
        return buf
    }
}
