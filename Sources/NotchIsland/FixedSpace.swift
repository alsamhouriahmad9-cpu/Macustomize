import AppKit

/// Keeps the island fixed on the notch while you swipe between desktops.
/// macOS slides every window along with the desktop (even ones on all desktops); only things in a
/// separate layer above the desktops stay put, like the menu bar. This makes such a layer and
/// puts the island in it. Uses private window-server calls, looked up at run time: if any is
/// missing, nothing happens and the island just behaves like a normal all-desktops window.
@MainActor
final class FixedSpace {
    private typealias MainConn = @convention(c) () -> Int32
    private typealias Create = @convention(c) (Int32, Int32, CFDictionary?) -> UInt64
    private typealias SetLevel = @convention(c) (Int32, UInt64, Int32) -> Int32
    private typealias Spaces = @convention(c) (Int32, CFArray) -> Int32
    private typealias AddWindows = @convention(c) (Int32, CFArray, CFArray) -> Int32

    private var space: UInt64 = 0
    private var conn: Int32 = 0
    private var add: AddWindows?
    private var remove: AddWindows?

    init() {
        let h = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW)
        func sym<T>(_ n: String, _ t: T.Type) -> T? {
            guard let h, let p = dlsym(h, n) else { return nil }
            return unsafeBitCast(p, to: t)
        }
        guard let main = sym("SLSMainConnectionID", MainConn.self),
              let create = sym("SLSSpaceCreate", Create.self),
              let level = sym("SLSSpaceSetAbsoluteLevel", SetLevel.self),
              let show = sym("SLSShowSpaces", Spaces.self),
              let add = sym("SLSAddWindowsToSpaces", AddWindows.self) else { return }
        conn = main()
        space = create(conn, 1, nil)
        guard space != 0 else { return }
        _ = level(conn, space, 100)
        _ = show(conn, [NSNumber(value: space)] as CFArray)
        self.add = add
        remove = sym("SLSRemoveWindowsFromSpaces", AddWindows.self)
    }

    /// Puts a window into the fixed layer (call again after it's been ordered out and back).
    /// Takes a window back out of the fixed layer; it stays on every desktop like a normal window.
    /// Needed during drag-and-drop: macOS doesn't offer drops to windows in the fixed layer, so the
    /// file would fall through to whatever is underneath (often the desktop).
    func release(_ window: NSWindow) {
        guard let remove, space != 0, window.windowNumber > 0 else { return }
        _ = remove(conn, [NSNumber(value: window.windowNumber)] as CFArray, [NSNumber(value: space)] as CFArray)
    }

    func hold(_ window: NSWindow) {
        guard let add, space != 0, window.windowNumber > 0 else { return }
        _ = add(conn, [NSNumber(value: window.windowNumber)] as CFArray, [NSNumber(value: space)] as CFArray)
    }
}
