import Foundation

/// Keeps your settings in iCloud Drive (iCloud Drive › Macustomize › settings.json), so every Mac
/// signed in to your Apple ID gets the same setup. No separate account: your Apple ID is the sign-in.
///
/// Changes here are saved there a moment later; changes made on another Mac are picked up when
/// iCloud brings the file over. If both changed, the newest one wins.
@MainActor
final class CloudSync: ObservableObject {
    static let folder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs/Macustomize", isDirectory: true)
    private static var file: URL { folder.appendingPathComponent("settings.json") }
    private static let enabledKey = "icloudSync"
    private static let lastSyncKey = "icloudSync.last"

    /// iCloud Drive is turned on for this Mac.
    static var available: Bool {
        FileManager.default.fileExists(atPath: folder.deletingLastPathComponent().path)
    }

    @Published var enabled: Bool {
        didSet {
            UserDefaults.standard.set(enabled, forKey: Self.enabledKey)
            if enabled { start(); syncNow() } else { stop() }
        }
    }
    @Published private(set) var lastSync: Date?
    @Published private(set) var lastFrom: String?
    @Published private(set) var problem: String?

    private weak var settings: Settings?
    private var uploadWork: DispatchWorkItem?
    private var watcher: DispatchSourceFileSystemObject?
    private var poll: Timer?
    /// What we last wrote or read, so our own writes don't come back as "changes".
    private var lastJSON: Data?
    private(set) var applyingRemote = false

    private struct Envelope: Codable {
        var savedAt: Date
        var device: String
        var settings: Data // the settings JSON, as stored on the Mac
    }

    init(settings: Settings) {
        self.settings = settings
        enabled = UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true
        lastSync = UserDefaults.standard.object(forKey: Self.lastSyncKey) as? Date
        if enabled {
            start()
            syncNow()
        }
    }

    // MARK: Saving

    /// Called whenever a setting changes on this Mac.
    func localChanged() {
        guard enabled, !applyingRemote else { return }
        uploadWork?.cancel()
        let w = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.upload() } }
        uploadWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: w)
    }

    private func upload() {
        guard enabled, Self.available, let settings,
              let json = try? JSONEncoder().encode(settings.data) else { return }
        if json == lastJSON { return }
        let env = Envelope(savedAt: Date(), device: Host.current().localizedName ?? "this Mac", settings: json)
        do {
            try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            let enc = JSONEncoder()
            enc.dateEncodingStrategy = .iso8601
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            try enc.encode(env).write(to: Self.file, options: .atomic)
            lastJSON = json
            noteSynced(env.savedAt, from: env.device)
            problem = nil
        } catch {
            problem = "Couldn't save to iCloud Drive: \(error.localizedDescription)"
        }
    }

    // MARK: Loading

    /// Compares this Mac's settings with iCloud's and brings the older side up to date.
    func syncNow() {
        guard enabled else { return }
        guard Self.available else {
            problem = "iCloud Drive is off. Turn it on in System Settings › Apple Account › iCloud."
            return
        }
        problem = nil
        guard let data = try? Data(contentsOf: Self.file) else {
            upload() // nothing in iCloud yet: this Mac's settings go up
            return
        }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        guard let env = try? dec.decode(Envelope.self, from: data) else {
            problem = "The settings file in iCloud Drive couldn't be read; this Mac's settings will replace it."
            upload()
            return
        }
        if env.settings == lastJSON { return }
        let mine = (try? JSONEncoder().encode(settings?.data)) ?? Data()
        if env.settings == mine {
            lastJSON = mine
            noteSynced(env.savedAt, from: env.device)
            return
        }
        // Newer in iCloud than our last sync (or we've never synced on this Mac): take it.
        if lastSync == nil || env.savedAt > (lastSync ?? .distantPast) {
            applyingRemote = true
            settings?.applySynced(env.settings)
            applyingRemote = false
            lastJSON = env.settings
            noteSynced(env.savedAt, from: env.device)
        } else {
            upload() // this Mac changed since: its settings are the newer ones
        }
    }

    private func noteSynced(_ date: Date, from device: String) {
        lastSync = date
        lastFrom = device
        UserDefaults.standard.set(date, forKey: Self.lastSyncKey)
    }

    // MARK: Watching for changes from other Macs

    private func start() {
        stop()
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        let fd = open(Self.folder.path, O_EVTONLY)
        if fd >= 0 {
            let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete, .extend], queue: .main)
            src.setEventHandler { [weak self] in
                // Let iCloud finish writing before reading.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { MainActor.assumeIsolated { self?.syncNow() } }
            }
            src.setCancelHandler { close(fd) }
            src.resume()
            watcher = src
        }
        // A slow check as a backup (iCloud doesn't always touch the folder).
        let t = Timer.scheduledTimer(withTimeInterval: 120, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.syncNow() }
        }
        t.tolerance = 30
        poll = t
    }

    private func stop() {
        watcher?.cancel(); watcher = nil
        poll?.invalidate(); poll = nil
        uploadWork?.cancel(); uploadWork = nil
    }
}
