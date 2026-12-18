import AppKit
import CryptoKit
import Network
import Security

/// Signs in to your Spotify account (with your own free Spotify developer Client ID) and reads
/// your playlists, Liked Songs and saved albums. Uses the PKCE sign-in flow: no password or
/// secret ever passes through this app, and the sign-in token is kept in your Keychain.
@MainActor
final class SpotifyAccount: ObservableObject {
    static let port: UInt16 = 43821
    static let redirect = "http://127.0.0.1:\(port)/callback"
    private static let scopes = "playlist-read-private playlist-read-collaborative user-library-read user-read-private"

    @Published private(set) var playlists: [SavedPlaylist] = []
    @Published private(set) var userName: String?
    @Published private(set) var message: String?
    @Published private(set) var busy = false
    @Published private(set) var connected = false

    private var accessToken: String?
    private var expiry = Date.distantPast
    private var clientID = ""
    private var verifier = ""
    private var state = ""
    private var listener: NWListener?
    private var refreshTimer: Timer?

    init() {
        connected = Keychain.get() != nil
        if let id = UserDefaults.standard.string(forKey: "spotify.clientID") { clientID = id }
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 1800, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
        reload()
    }

    // MARK: Sign in

    func connect(clientID raw: String) {
        let id = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { message = "Paste your Client ID first."; return }
        clientID = id
        UserDefaults.standard.set(id, forKey: "spotify.clientID")
        verifier = Self.randomString(64)
        state = Self.randomString(16)
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URL
        guard startListener() else { return }

        var c = URLComponents(string: "https://accounts.spotify.com/authorize")!
        c.queryItems = [
            .init(name: "client_id", value: id), .init(name: "response_type", value: "code"),
            .init(name: "redirect_uri", value: Self.redirect), .init(name: "scope", value: Self.scopes),
            .init(name: "code_challenge_method", value: "S256"), .init(name: "code_challenge", value: challenge),
            .init(name: "state", value: state),
        ]
        busy = true
        message = "Finish signing in in your browser…"
        NSWorkspace.shared.open(c.url!)
    }

    func disconnect() {
        Keychain.delete()
        accessToken = nil
        connected = false
        playlists = []
        userName = nil
        message = "Disconnected."
    }

    /// A tiny web server on 127.0.0.1 that only waits for Spotify to send you back after signing in.
    private func startListener() -> Bool {
        listener?.cancel()
        do {
            let params = NWParameters.tcp
            params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: Self.port)!)
            let l = try NWListener(using: params)
            l.newConnectionHandler = { [weak self] conn in
                conn.start(queue: .main)
                conn.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { data, _, _, _ in
                    let request = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                    let page = "<html><body style='font-family:-apple-system;background:#1c1512;color:#f6ecdf;text-align:center;padding-top:80px'><h2>You're connected to Macustomize ☕</h2><p>You can close this tab.</p></body></html>"
                    let response = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(page.utf8.count)\r\nConnection: close\r\n\r\n\(page)"
                    conn.send(content: response.data(using: .utf8), completion: .contentProcessed { _ in conn.cancel() })
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated { self?.handleCallback(request) }
                    }
                }
            }
            l.start(queue: .main)
            listener = l
            return true
        } catch {
            message = "Couldn't start sign-in (port \(Self.port) is busy). Try again in a moment."
            return false
        }
    }

    private func handleCallback(_ request: String) {
        guard let line = request.split(separator: "\r\n").first,
              let path = line.split(separator: " ").dropFirst().first,
              let comps = URLComponents(string: "http://127.0.0.1" + path),
              comps.path == "/callback" else { return }
        listener?.cancel()
        listener = nil
        let q = Dictionary(uniqueKeysWithValues: (comps.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        if let err = q["error"] {
            busy = false
            message = err == "access_denied" ? "Sign-in was cancelled." : "Spotify said: \(err)"
            return
        }
        guard q["state"] == state, let code = q["code"] else {
            busy = false
            message = "Sign-in didn't match. Please try again."
            return
        }
        Task { await exchange(code: code) }
    }

    private func exchange(code: String) async {
        let ok = await token(form: [
            "grant_type": "authorization_code", "code": code, "redirect_uri": Self.redirect,
            "client_id": clientID, "code_verifier": verifier,
        ])
        busy = false
        if ok {
            connected = true
            message = nil
            await loadLibrary()
        }
    }

    // MARK: Tokens

    private func token(form: [String: String]) async -> Bool {
        var req = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var c = URLComponents()
        c.queryItems = form.map { URLQueryItem(name: $0.key, value: $0.value) }
        req.httpBody = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            message = "Couldn't reach Spotify. Are you online?"
            return false
        }
        guard let access = json["access_token"] as? String else {
            message = "Spotify said: " + ((json["error_description"] as? String) ?? (json["error"] as? String) ?? "sign-in failed")
            return false
        }
        accessToken = access
        expiry = Date().addingTimeInterval((json["expires_in"] as? Double ?? 3600) - 60)
        if let refresh = json["refresh_token"] as? String { Keychain.set(refresh) }
        return true
    }

    private func validToken() async -> String? {
        if let accessToken, Date() < expiry { return accessToken }
        guard let refresh = Keychain.get(), !clientID.isEmpty else { return nil }
        let ok = await token(form: ["grant_type": "refresh_token", "refresh_token": refresh, "client_id": clientID])
        if !ok { connected = false }
        return ok ? accessToken : nil
    }

    // MARK: Library

    func reload() {
        guard connected else { return }
        Task { await loadLibrary() }
    }

    private func get(_ path: String) async -> [String: Any]? {
        guard let t = await validToken() else { return nil }
        var req = URLRequest(url: URL(string: "https://api.spotify.com/v1" + path)!)
        req.setValue("Bearer \(t)", forHTTPHeaderField: "Authorization")
        guard let (data, resp) = try? await URLSession.shared.data(for: req) else { return nil }
        if let http = resp as? HTTPURLResponse, http.statusCode == 403 {
            message = "Spotify refused (403). In your Spotify developer app, add your account under User Management."
            return nil
        }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    private func loadLibrary() async {
        busy = true
        defer { busy = false }
        guard let me = await get("/me") else { return }
        userName = me["display_name"] as? String ?? me["id"] as? String
        var lists: [SavedPlaylist] = []
        if let id = me["id"] as? String {
            lists.append(SavedPlaylist(id: "liked", name: "Liked Songs", uri: "spotify:user:\(id):collection", imageURL: nil))
        }
        if let pl = await get("/me/playlists?limit=50"), let items = pl["items"] as? [[String: Any]] {
            for p in items {
                guard let uri = p["uri"] as? String, let name = p["name"] as? String else { continue }
                let img = (p["images"] as? [[String: Any]])?.first?["url"] as? String
                lists.append(SavedPlaylist(id: uri, name: name, uri: uri, imageURL: img))
            }
        }
        if let al = await get("/me/albums?limit=30"), let items = al["items"] as? [[String: Any]] {
            for item in items {
                guard let a = item["album"] as? [String: Any], let uri = a["uri"] as? String,
                      let name = a["name"] as? String else { continue }
                let img = (a["images"] as? [[String: Any]])?.first?["url"] as? String
                lists.append(SavedPlaylist(id: uri, name: name, uri: uri, imageURL: img))
            }
        }
        playlists = lists
        message = nil
    }

    /// Songs matching what you typed (needs you signed in).
    func searchTracks(_ text: String) async -> [SongResult] {
        guard let q = text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let json = await get("/search?type=track&limit=3&q=\(q)"),
              let items = (json["tracks"] as? [String: Any])?["items"] as? [[String: Any]] else { return [] }
        return items.compactMap { t in
            guard let uri = t["uri"] as? String, let name = t["name"] as? String else { return nil }
            let artists = (t["artists"] as? [[String: Any]])?.compactMap { $0["name"] as? String }.joined(separator: ", ") ?? ""
            let images = ((t["album"] as? [String: Any])?["images"] as? [[String: Any]]) ?? []
            return SongResult(title: name, artist: artists, uri: uri, imageURL: images.last?["url"] as? String)
        }
    }

    // MARK: Helpers

    private static func randomString(_ n: Int) -> String {
        let chars = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        return String((0..<n).map { _ in chars[Int.random(in: 0..<chars.count)] })
    }
}

private extension Data {
    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}

/// Stores the Spotify sign-in token in your login Keychain.
private enum Keychain {
    static let service = "local.notchisland.spotify"

    static func get() -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static func set(_ value: String) {
        delete()
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecValueData as String: Data(value.utf8)]
        SecItemAdd(q as CFDictionary, nil)
    }

    static func delete() {
        SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service] as CFDictionary)
    }
}
