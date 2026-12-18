// Usage: swift tools/prep-audio.swift <in> <out.m4a> <startSec> <lengthSec> <crossfadeSec>
// Cuts a piece of a recording and blends its end into its start, so it loops with no seam.
import AVFoundation

let a = CommandLine.arguments
let inURLs = a[1].split(separator: "+").map { URL(fileURLWithPath: String($0)) }
let outURL = URL(fileURLWithPath: a[2])
let start = Double(a[3])!, length = Double(a[4])!, fade = Double(a[5])!
// Optional: high-pass Hz (removes rumble), low-pass Hz (trims hiss), target loudness (RMS). 0 = off.
let highPass = a.count > 6 ? Double(a[6])! : 0
let lowPass = a.count > 7 ? Double(a[7])! : 0
let targetRMS = a.count > 8 ? Float(a[8])! : 0.1

var rate = 44_100.0
var layers: [[[Float]]] = []
for url in inURLs {
    let file = try AVAudioFile(forReading: url)
    rate = file.processingFormat.sampleRate
    let total = AVAudioFrameCount(min(Double(file.length) / rate - start, length + fade) * rate)
    file.framePosition = AVAudioFramePosition(start * rate)
    let raw = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: total)!
    try file.read(into: raw, frameCount: total)
    let inCh = Int(raw.format.channelCount)
    var chans: [[Float]] = []
    var e: Float = 0
    for c in 0..<2 {
        let p = raw.floatChannelData![min(c, inCh - 1)]
        let ch = Array(UnsafeBufferPointer(start: p, count: Int(raw.frameLength)))
        for v in ch { e += v * v }
        chans.append(ch)
    }
    let r = (e / Float(2 * Int(raw.frameLength))).squareRoot()
    layers.append(chans.map { $0.map { $0 / max(r, 1e-5) } }) // equal loudness per layer
}
let fmt = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)!
let frames = layers.map { $0[0].count }.min()!
let src = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(frames))!
src.frameLength = AVAudioFrameCount(frames)
for c in 0..<2 {
    let d = src.floatChannelData![c]
    for i in 0..<frames { d[i] = layers.reduce(0) { $0 + $1[c][i] } }
}

// Tone: one-pole high-pass (rumble out) and one-pole low-pass (hiss trimmed gently).
for c in 0..<2 {
    let d = src.floatChannelData![c], n = Int(src.frameLength)
    if highPass > 0 {
        let k = Float(exp(-2 * Double.pi * highPass / rate))
        var x1: Float = d[0], y: Float = 0
        for i in 0..<n { let x = d[i]; y = k * (y + x - x1); x1 = x; d[i] = y }
    }
    if lowPass > 0 {
        let k = Float(1 - exp(-2 * Double.pi * lowPass / rate))
        var y: Float = d[0]
        for i in 0..<n { y += k * (d[i] - y); d[i] = y }
    }
}

// Round off only the rare very loud drop (5x the average level); everything else is untouched.
if a.count > 9, let lim = Float(a[9]), lim > 0 {
    for c in 0..<2 {
        let d = src.floatChannelData![c], n = Int(src.frameLength)
        var e: Float = 0
        for i in 0..<n { e += d[i] * d[i] }
        let t = (e / Float(n)).squareRoot() * lim
        for i in 0..<n where abs(d[i]) > t * 0.7 {
            let x = abs(d[i]) - t * 0.7
            d[i] = (d[i] < 0 ? -1 : 1) * (t * 0.7 + t * 0.3 * tanh(x / (t * 0.3)))
        }
    }
}

let F = Int(fade * rate)
let N = Int(src.frameLength) - F
let out = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(N))!
out.frameLength = AVAudioFrameCount(N)
var peak: Float = 0
var energy: Float = 0
for c in 0..<2 {
    let s = src.floatChannelData![c], o = out.floatChannelData![c]
    for i in 0..<N { o[i] = s[i] }
    // equal-power blend of the tail into the head
    for i in 0..<F {
        let t = Float(i) / Float(F)
        o[i] = s[i] * sin(t * .pi / 2) + s[N + i] * cos(t * .pi / 2)
    }
    for i in 0..<N { peak = max(peak, abs(o[i])); energy += o[i] * o[i] }
}
// even out loudness between sounds
let rms = (energy / Float(2 * N)).squareRoot()
let gain = peak > 0 ? min(targetRMS / max(rms, 1e-4), 0.98 / peak, 6) : 1
for c in 0..<2 { let o = out.floatChannelData![c]; for i in 0..<N { o[i] *= gain } }

try? FileManager.default.removeItem(at: outURL)
let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate,
                               AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 128_000]
func write() throws {
    // In its own scope so the file is closed (and finished) before the tool exits.
    let w = try AVAudioFile(forWriting: outURL, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
    try w.write(from: out)
}
try write()
print("\(outURL.lastPathComponent): \(String(format: "%.1f", Double(N) / rate))s")
