import AppKit

struct SongResult: Identifiable, Equatable {
    var id: String { uri }
    let title: String
    let artist: String
    let uri: String
    let imageURL: String?
}

/// The little search field on the song card: Spotify songs while Spotify plays,
/// YouTube videos while YouTube plays.
@MainActor
final class MusicSearch: ObservableObject {
    @Published var active = false
    @Published var query = ""
    @Published private(set) var results: [SongResult] = []
    @Published private(set) var busy = false
    @Published private(set) var note: String?

    private let player: NowPlayingMonitor
    private let account: SpotifyAccount
    var makeKey: () -> Void = {}

    init(player: NowPlayingMonitor, account: SpotifyAccount) {
        self.player = player
        self.account = account
    }

    enum Kind { case spotify, youTube }

    /// What the field searches for the song that's playing (nil: no search for that player).
    static func kind(for t: TrackInfo) -> Kind? {
        if t.source == NowPlayingMonitor.spotify { return .spotify }
        if NowPlayingMonitor.isBrowser(t.source) || t.appName.localizedCaseInsensitiveContains("youtube") { return .youTube }
        return nil
    }

    func open() {
        active = true
        results = []
        note = nil
        makeKey()
    }

    func close() {
        active = false
        query = ""
        results = []
        note = nil
    }

    func submit() {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let t = player.track, let kind = Self.kind(for: t) else { return }
        switch kind {
        case .spotify:
            if account.connected {
                busy = true
                note = nil
                Task {
                    let found = await account.searchTracks(text)
                    busy = false
                    results = found
                    if found.isEmpty { note = "No songs found" }
                }
            } else if let q = text.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
                      let url = URL(string: "spotify:search:\(q)") {
                NSWorkspace.shared.open(url) // Spotify's own search page
                close()
            }
        case .youTube:
            guard let q = text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
                  let url = URL(string: "https://www.youtube.com/results?search_query=\(q)") else { return }
            player.openYouTube(url)
            close()
        }
    }

    func play(_ r: SongResult) {
        player.playSpotifyTrack(uri: r.uri)
        close()
    }
}
