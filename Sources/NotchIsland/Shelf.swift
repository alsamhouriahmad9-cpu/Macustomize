import AppKit
import QuickLookThumbnailing

struct ShelfItem: Identifiable, Equatable {
    var id: String { url.path }
    var url: URL
    var name: String
    var icon: NSImage

    static func == (a: ShelfItem, b: ShelfItem) -> Bool { a.url == b.url && a.name == b.name }
}

/// Files you drop on the notch, kept handy until you drag them out or remove them.
/// Uses bookmarks, so a file that's moved or renamed is still found.
@MainActor
final class Shelf: ObservableObject {
    private static let key = "shelf.bookmarks.v2"
    @Published private(set) var items: [ShelfItem] = []
    @Published private(set) var thumbnails: [String: NSImage] = [:]

    init() {
        let ud = UserDefaults.standard
        if let marks = ud.array(forKey: Self.key) as? [Data] {
            items = marks.compactMap(Self.resolve).compactMap(Self.make)
        } else if let paths = ud.stringArray(forKey: "shelf.v1") { // older versions saved plain paths
            items = paths.map { URL(fileURLWithPath: $0) }.compactMap(Self.make)
        }
        save()
        items.forEach(loadThumbnail)
    }

    func add(_ urls: [URL]) {
        for url in urls where !items.contains(where: { $0.url == url }) {
            if let item = Self.make(url) {
                items.append(item)
                loadThumbnail(item)
            }
        }
        save()
    }

    func remove(_ item: ShelfItem) {
        items.removeAll { $0 == item }
        save()
    }

    func clear() {
        items.removeAll()
        thumbnails.removeAll()
        save()
    }

    func open(_ item: ShelfItem) { NSWorkspace.shared.open(item.url) }
    func reveal(_ item: ShelfItem) { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }

    func airDrop(_ item: ShelfItem) {
        NSSharingService(named: .sendViaAirDrop)?.perform(withItems: [item.url])
    }

    func copy(_ item: ShelfItem) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([item.url as NSURL])
    }

    func shareServices(_ item: ShelfItem) -> [NSSharingService] {
        NSSharingService.sharingServices(forItems: [item.url])
    }

    private func loadThumbnail(_ item: ShelfItem) {
        let req = QLThumbnailGenerator.Request(fileAt: item.url, size: CGSize(width: 88, height: 88),
                                               scale: 2, representationTypes: .thumbnail)
        let key = item.id
        QLThumbnailGenerator.shared.generateBestRepresentation(for: req) { [weak self] rep, _ in
            guard let img = rep?.nsImage else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.thumbnails[key] = img }
            }
        }
    }

    private func save() {
        let marks = items.compactMap { try? $0.url.bookmarkData() }
        UserDefaults.standard.set(marks, forKey: Self.key)
        UserDefaults.standard.removeObject(forKey: "shelf.v1")
    }

    private static func resolve(_ data: Data) -> URL? {
        var stale = false
        return try? URL(resolvingBookmarkData: data, bookmarkDataIsStale: &stale)
    }

    private static func inTrash(_ url: URL) -> Bool {
        url.path.contains("/.Trash/") || url.path.contains("/.Trashes/")
    }

    /// Drops files that were deleted or moved to the Trash since they were added.
    func prune() {
        let gone = items.filter { !FileManager.default.fileExists(atPath: $0.url.path) || Self.inTrash($0.url) }
        for item in gone { remove(item) }
    }

    private static func make(_ url: URL) -> ShelfItem? {
        guard FileManager.default.fileExists(atPath: url.path), !inTrash(url) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icon.size = NSSize(width: 64, height: 64)
        return ShelfItem(url: url, name: FileManager.default.displayName(atPath: url.path), icon: icon)
    }
}
