import Foundation
import AppKit

/// Time-synced lyrics for the song that's playing, from LRCLIB (a free, open lyrics database).
/// Only the song's title, artist, album and length are sent to look it up.
@MainActor
final class LyricsStore: ObservableObject {
    struct Word {
        let text: String
        let start: Double
        let end: Double
    }
    struct Line {
        let time: Double
        let text: String
        var words: [Word] = []
        var wordTimed = false   // the lyrics say exactly when each word starts
    }

    /// Where the singer is: the line, which word, and how far through that word (0…1).
    struct Now {
        let words: [Word]
        let current: Int      // index of the word being sung (-1 = not started yet)
        let progress: Double  // how far through the current word
        let instrumental: Bool
    }

    @Published private(set) var lines: [Line] = []
    /// Timing correction in use for this song (seconds, + = lyrics later): your own fix for it,
    /// or, with automatic timing on, what you usually fix songs by.
    @Published private(set) var songOffset: Double = 0
    /// True when you've fixed this song yourself (shows the badge with its reset button).
    @Published private(set) var hasOwnFix = false
    /// Learn a default from your fixes and apply it to songs you haven't fixed.
    var autoTiming = true { didSet { refreshOffset() } }
    /// Applies to every song (Settings).
    var defaultOffset: Double = 0
    private static let offsetsKey = "lyrics.offsets.v1"
    private var offsets: [String: Double] = (UserDefaults.standard.dictionary(forKey: "lyrics.offsets.v1") as? [String: Double] ?? [:]).filter { $0.value != 0 }

    func nudge(_ seconds: Double) {
        guard !key.isEmpty else { return }
        let v = ((songOffset + seconds) * 10).rounded() / 10
        offsets[key] = v == 0 ? nil : v   // back to zero: no fix of your own for this song any more
        UserDefaults.standard.set(offsets, forKey: Self.offsetsKey)
        refreshOffset()
    }

    func resetOffset() {
        guard !key.isEmpty else { return }
        offsets[key] = nil
        UserDefaults.standard.set(offsets, forKey: Self.offsetsKey)
        refreshOffset()
    }

    /// What you usually fix songs by: the middle value of your fixes, once you've fixed 2 or more.
    var learnedOffset: Double {
        let v = offsets.values.sorted()
        guard v.count >= 2 else { return 0 }
        let mid = v.count % 2 == 1 ? v[v.count / 2] : (v[v.count / 2 - 1] + v[v.count / 2]) / 2
        return (max(-2, min(2, mid)) * 10).rounded() / 10
    }

    private func refreshOffset() {
        if let own = offsets[key] { songOffset = own; hasOwnFix = true }
        else { songOffset = autoTiming ? learnedOffset : 0; hasOwnFix = false }
    }

    /// The song position to look up, after all corrections.
    func adjusted(_ position: Double) -> Double { position - songOffset - defaultOffset }

    /// Show lyrics this much ahead of Spotify's reported position: sound reaches your ears a moment
    /// after Spotify reports it, and a highlight that lands right on the word feels late.
    static let lead = 1.0

    var enabled = true { didSet { if !enabled { lines = []; key = "" } } }
    private var key = ""
    private var cache: [String: [Line]] = [:]
    private var task: Task<Void, Never>?

    var available: Bool { !lines.isEmpty }

    func update(for track: TrackInfo?) {
        guard enabled, let t = track, !t.title.isEmpty else { lines = []; key = ""; return }
        let k = "\(t.title)|\(t.artist)"
        guard k != key else { return }
        key = k
        refreshOffset()
        lines = []
        task?.cancel()
        if let hit = cache[k] { lines = hit; return }
        let duration = t.duration
        task = Task { [weak self] in
            let found = await Self.fetch(title: t.title, artist: t.artist, duration: duration)
            guard !Task.isCancelled, let self, self.key == k else { return }
            if self.cache.count > 40 { self.cache.removeAll() }
            self.cache[k] = found
            self.lines = found
        }
    }

    /// The line being sung at this point in the song (nil before the first line or in long gaps).
    func line(at position: Double) -> String? {
        guard !lines.isEmpty else { return nil }
        var lo = 0, hi = lines.count - 1, best = -1
        while lo <= hi {
            let mid = (lo + hi) / 2
            if lines[mid].time <= position + 0.25 { best = mid; lo = mid + 1 } else { hi = mid - 1 }
        }
        guard best >= 0 else { return nil }
        let text = lines[best].text
        return text.isEmpty ? "♪" : text
    }

    /// How much of the line has been sung, 0…1, measured by the words' real on-screen widths,
    /// so the highlight glides smoothly through each word instead of jumping.
    func sweep(_ now: Now) -> Double { sweep(now, progress: now.progress) }

    /// Where the sweep will be when the current word is finished.
    func sweepEnd(_ now: Now) -> Double { sweep(now, progress: 1) }

    private func sweep(_ now: Now, progress: Double) -> Double {
        guard !now.words.isEmpty, now.current >= 0 else { return 0 }
        let now = Now(words: now.words, current: now.current, progress: progress, instrumental: now.instrumental)
        let widths = wordWidths(now.words)
        let space = widths.space
        var done: Double = 0
        for i in 0..<now.current { done += widths.words[i] + space }
        done += widths.words[now.current] * now.progress
        return min(1, done / max(widths.total, 1))
    }

    /// A line too long for the island is shown in parts, one after another as they're sung,
    /// so every word gets shown instead of being cut off with "…".
    func fitting(_ now: Now, width: Double) -> Now {
        guard width > 40, now.words.count > 1 else { return now }
        let ws = wordWidths(now.words)
        let limit = width / 0.85   // the line may shrink a little to fit
        guard ws.total > limit else { return now }
        let parts = Int((ws.total / limit).rounded(.up))
        let target = ws.total / Double(parts)
        // split into parts of about equal width
        var chunks: [Range<Int>] = [], start = 0, acc = 0.0
        for i in now.words.indices {
            let add = ws.words[i] + (i > start ? ws.space : 0)
            if i > start, (acc + add > limit || (acc >= target && chunks.count < parts - 1)) {
                chunks.append(start..<i); start = i; acc = ws.words[i]
            } else { acc += add }
        }
        chunks.append(start..<now.words.count)
        let at = max(0, now.current)
        let r = chunks.first { $0.contains(at) } ?? chunks[0]
        return Now(words: Array(now.words[r]), current: now.current < 0 ? -1 : now.current - r.lowerBound,
                   progress: now.progress, instrumental: false)
    }

    private var widthCache: [String: (words: [Double], space: Double, total: Double)] = [:]

    private func wordWidths(_ words: [Word]) -> (words: [Double], space: Double, total: Double) {
        let key = words.map(\.text).joined(separator: " ")
        if let hit = widthCache[key] { return hit }
        let font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        func w(_ s: String) -> Double { Double((s as NSString).size(withAttributes: [.font: font]).width) }
        let ws = words.map { w($0.text) }
        let space = w(" ")
        let total = ws.reduce(0, +) + space * Double(max(0, ws.count - 1))
        if widthCache.count > 200 { widthCache.removeAll() }
        widthCache[key] = (ws, space, total)
        return (ws, space, total)
    }

    /// Song positions (from `position` up to `ahead` seconds later) where a word or line starts.
    func boundaries(from position: Double, ahead: Double = 30) -> [Double] {
        var out: [Double] = []
        for line in lines where line.time < position + ahead {
            if line.time > position { out.append(line.time) }
            for w in line.words where w.start > position && w.start < position + ahead {
                out.append(w.start); out.append(w.end)
            }
        }
        return out.sorted()
    }

    func now(at position: Double) -> Now? {
        guard !lines.isEmpty else { return nil }
        var lo = 0, hi = lines.count - 1, best = -1
        while lo <= hi {
            let mid = (lo + hi) / 2
            if lines[mid].time <= position { best = mid; lo = mid + 1 } else { hi = mid - 1 }
        }
        guard best >= 0 else {
            // before the first line: show it, nothing sung yet
            return Now(words: lines[0].words, current: -1, progress: 0, instrumental: lines[0].words.isEmpty)
        }
        let line = lines[best]
        guard !line.words.isEmpty else { return Now(words: [], current: -1, progress: 0, instrumental: true) }
        var cur = -1
        for (i, w) in line.words.enumerated() where w.start <= position { cur = i }
        var prog = 0.0
        if cur >= 0 {
            let w = line.words[cur]
            prog = w.end > w.start ? min(1, max(0, (position - w.start) / (w.end - w.start))) : 1
        }
        return Now(words: line.words, current: cur, progress: prog, instrumental: false)
    }

    /// The timed lyrics for this song. Volunteers upload these, and now and then one version is
    /// seconds off, so this picks the version whose timing most of the others agree with.
    private static func fetch(title: String, artist: String, duration: Double) async -> [Line] {
        let versions = await fetchVersions(title: title, artist: artist, duration: duration)
        func firstSung(_ l: [Line]) -> Double { l.first?.time ?? 0 }
        let best = versions.count > 2 ? versions.min { a, b in
            versions.reduce(0) { $0 + abs(firstSung($1) - firstSung(a)) } <
            versions.reduce(0) { $0 + abs(firstSung($1) - firstSung(b)) }
        } ?? [] : versions.first ?? []
        // A version that times every word is far more exact than estimating; use it if it agrees.
        if let timed = versions.first(where: { v in v.contains(where: \.wordTimed) && abs(firstSung(v) - firstSung(best)) < 0.6 }) {
            return timed
        }
        return best
    }

    /// "Song - Remastered 2011" / "Song (feat. X)" → "Song"; "A, B & C" → "A".
    static func cleanTitle(_ t: String) -> String {
        var s = t.replacingOccurrences(of: #"\s*[\(\[][^\)\]]*(feat|ft\.|with|from|remaster|version|edit|live|mono|stereo)[^\)\]]*[\)\]]"#,
                                       with: "", options: [.regularExpression, .caseInsensitive])
        if let r = s.range(of: #"\s+-\s+.*(remaster|version|edit|live|mix|mono|stereo|from).*$"#,
                           options: [.regularExpression, .caseInsensitive]) { s.removeSubrange(r) }
        return s.trimmingCharacters(in: .whitespaces)
    }
    static func mainArtist(_ a: String) -> String {
        a.components(separatedBy: CharacterSet(charactersIn: ",")).first?
            .replacingOccurrences(of: #"\s+(feat\.?|ft\.|x)\s+.*$"#, with: "", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: .whitespaces) ?? a
    }

    private static func search(_ items: [URLQueryItem]) async -> [[String: Any]] {
        var c = URLComponents(string: "https://lrclib.net/api/search")!
        c.queryItems = items
        var req = URLRequest(url: c.url!, timeoutInterval: 8)
        req.setValue("Macustomize/2.0 (macOS app)", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        return list
    }

    private static func fetchVersions(title: String, artist: String, duration: Double) async -> [[Line]] {
        // Try the exact names, then cleaned-up names, then a looser search.
        let t2 = cleanTitle(title), a2 = mainArtist(artist)
        let attempts: [[URLQueryItem]] = [
            [.init(name: "track_name", value: title), .init(name: "artist_name", value: artist)],
            [.init(name: "track_name", value: t2), .init(name: "artist_name", value: a2)],
            [.init(name: "q", value: "\(t2) \(a2)")],
        ]
        var usable: [(Double, String)] = []
        var tried = Set<String>()
        for items in attempts where usable.isEmpty {
            let sig = items.map { $0.value ?? "" }.joined(separator: "|")
            guard tried.insert(sig).inserted else { continue }
            usable = await search(items).compactMap { item -> (Double, String)? in
                guard let lrc = item["syncedLyrics"] as? String, !lrc.isEmpty else { return nil }
                let d = item["duration"] as? Double ?? 0
                guard duration <= 0 || abs(d - duration) <= 10 else { return nil }
                return (abs(d - duration), lrc)
            }
            .sorted { $0.0 < $1.0 }
        }
        var seen = Set<String>(), out: [[Line]] = []
        for (_, lrc) in usable {
            let lines = parse(lrc)
            let sig = lines.prefix(4).map { String(format: "%.1f", $0.time) }.joined(separator: ",")
            guard !lines.isEmpty, seen.insert(sig).inserted else { continue }
            out.append(lines)
            if out.count == 6 { break }
        }
        return out
    }

    /// Reads "[01:23.45] words" lines. Word timings ("<01:23.80>word") are used when present;
    /// otherwise each word gets a share of the line's time by how many syllables it has.
    static func parse(_ lrc: String) -> [Line] {
        var raw: [(Double, String)] = []
        for rawLine in lrc.split(whereSeparator: \.isNewline) {
            var rest = Substring(rawLine)
            var times: [Double] = []
            while rest.hasPrefix("["), let close = rest.firstIndex(of: "]") {
                if let t = stamp(rest[rest.index(after: rest.startIndex)..<close]) { times.append(t) }
                rest = rest[rest.index(after: close)...]
            }
            let text = String(rest).trimmingCharacters(in: .whitespaces)
            for t in times { raw.append((t, text)) }
        }
        raw.sort { $0.0 < $1.0 }

        var out: [Line] = []
        for (i, (start, text)) in raw.enumerated() {
            let next = i + 1 < raw.count ? raw[i + 1].0 : start + 6
            out.append(Line(time: start, text: plain(text), words: words(text, start: start, next: next),
                            wordTimed: text.range(of: #"<\d+:\d+"#, options: .regularExpression) != nil))
        }
        return out
    }

    private static func stamp(_ s: Substring) -> Double? {
        let parts = s.split(separator: ":")
        guard parts.count == 2, let m = Double(parts[0]), let sec = Double(parts[1]) else { return nil }
        return m * 60 + sec
    }

    private static func plain(_ text: String) -> String {
        text.replacingOccurrences(of: #"<\d+:\d+(\.\d+)?>"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    private static func words(_ text: String, start: Double, next: Double) -> [Word] {
        // Word-timed lyrics ("<mm:ss.xx>word")
        if text.contains("<") {
            var timed: [(String, Double)] = []
            let scanner = text as NSString
            let re = try! NSRegularExpression(pattern: #"<(\d+:\d+(?:\.\d+)?)>\s*([^<]*)"#)
            for m in re.matches(in: text, range: NSRange(location: 0, length: scanner.length)) {
                let t = stamp(Substring(scanner.substring(with: m.range(at: 1)))) ?? start
                for (k, w) in scanner.substring(with: m.range(at: 2)).split(separator: " ").enumerated() {
                    timed.append((String(w), t + Double(k) * 0.05))
                }
            }
            if !timed.isEmpty {
                return timed.enumerated().map { i, w in
                    Word(text: w.0, start: w.1, end: i + 1 < timed.count ? timed[i + 1].1 : min(next, w.1 + 0.8))
                }
            }
        }
        // Estimated: share the line's time by syllables. Singers finish before the next line starts,
        // and in long gaps (an instrumental) a line doesn't stretch forever.
        let parts = plain(text).split(separator: " ").map(String.init)
        guard !parts.isEmpty else { return [] }
        let weights = parts.map { Double(syllables($0)) + ($0.last.map { ",.!?;:".contains($0) } == true ? 0.6 : 0) }
        let total = weights.reduce(0, +)
        let gap = max(0.4, next - start)
        // ≈ 0.3 s per syllable is a typical singing pace
        let sung = min(gap * 0.95, max(0.7, total * 0.3))
        var t = start
        return zip(parts, weights).map { w, weight in
            let d = sung * weight / total
            defer { t += d }
            return Word(text: w, start: t, end: t + d)
        }
    }

    /// Rough syllable count: groups of vowels.
    nonisolated static func syllables(_ word: String) -> Int {
        // Scripts without written vowels (Arabic, Hebrew…): about one syllable per 2 letters.
        let letters = word.unicodeScalars.filter { CharacterSet.letters.contains($0) }
        if letters.contains(where: { (0x0590...0x08FF).contains($0.value) || (0xFB1D...0xFEFF).contains($0.value) }) {
            return max(1, Int((Double(letters.count) / 2).rounded()))
        }
        let v = Set("aeiouyAEIOUYàáâäèéêëìíîïòóôöùúûü")
        var count = 0, inVowel = false
        for c in word {
            let isV = v.contains(c)
            if isV && !inVowel { count += 1 }
            inVowel = isV
        }
        if word.lowercased().hasSuffix("e") && count > 1 { count -= 1 } // silent e
        return max(1, count)
    }
}
