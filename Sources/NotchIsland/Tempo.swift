import Foundation
import Combine

/// The beat of the song that's playing, without listening to anything: the song's tempo (BPM)
/// comes from Deezer's free public music database, lined up with Spotify's playback position.
/// Only the song's title and artist are sent to look it up.
@MainActor
final class BeatClock: ObservableObject {
    static let shared = BeatClock()

    /// Seconds per beat (nil = tempo unknown, bars just bounce).
    @Published private(set) var period: Double?
    /// A moment (wall clock) when a beat lands. Beats repeat every `period` from here.
    @Published private(set) var anchor = Date()

    private var key = ""
    private var cache: [String: Double] = [:]   // song → BPM (0 = not listed)
    private var task: Task<Void, Never>?

    func update(for track: TrackInfo?) {
        guard let t = track, !t.title.isEmpty else { period = nil; key = ""; return }
        let k = "\(t.title)|\(t.artist)"
        if k != key {
            key = k
            period = nil
            task?.cancel()
            if let bpm = cache[k] { set(bpm: bpm, track: t) }
            else {
                task = Task { [weak self] in
                    let bpm = await Self.lookup(title: t.title, artist: t.artist) ?? 0
                    guard !Task.isCancelled, let self, self.key == k else { return }
                    if self.cache.count > 100 { self.cache.removeAll() }
                    self.cache[k] = bpm
                    self.set(bpm: bpm, track: t)
                }
            }
        } else if let p = period {
            align(period: p, track: t)
        }
    }

    private func set(bpm: Double, track: TrackInfo) {
        guard bpm > 40 else { period = nil; return }
        var b = bpm
        while b > 150 { b /= 2 }   // very fast songs: pulse on every other beat, looks calmer
        let p = 60 / b
        period = p
        align(period: p, track: track)
    }

    /// Beats counted from the start of the song, using where Spotify says it is.
    private func align(period p: Double, track: TrackInfo) {
        let now = Date()
        let pos = track.currentPosition(at: now)
        let a = now.addingTimeInterval(-pos.truncatingRemainder(dividingBy: p))
        // ignore tiny differences so the bars don't restart for nothing
        let shift = abs(a.timeIntervalSince(anchor)).truncatingRemainder(dividingBy: p)
        if min(shift, p - shift) > 0.03 { anchor = a }
    }

    private static func lookup(title: String, artist: String) async -> Double? {
        // "Feel It (From “Invincible”)" → "Feel It": extra notes in brackets confuse the search
        let clean = title.replacingOccurrences(of: #"\s*[\(\[].*?[\)\]]"#, with: "", options: .regularExpression)
            .components(separatedBy: " - ").first ?? title
        var c = URLComponents(string: "https://api.deezer.com/search")!
        c.queryItems = [.init(name: "q", value: "track:\"\(clean)\" artist:\"\(artist)\""), .init(name: "limit", value: "5")]
        guard let list = await json(c.url!)?["data"] as? [[String: Any]] else { return nil }
        for item in list.prefix(3) {
            guard let id = item["id"] as? Int,
                  let detail = await json(URL(string: "https://api.deezer.com/track/\(id)")!),
                  let bpm = detail["bpm"] as? Double, bpm > 40 else { continue }
            return bpm
        }
        return nil
    }

    private static func json(_ url: URL) async -> [String: Any]? {
        var req = URLRequest(url: url, timeoutInterval: 8)
        req.setValue("Macustomize/2.0 (macOS app)", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }
}
