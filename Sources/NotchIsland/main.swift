import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controller: NotchController?
    private var statusItem: NSStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let controller = NotchController()
        controller.show()
        self.controller = controller

        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main
        ) { [weak controller] _ in
            // Keep downloaded covers from piling up in memory.
URLCache.shared = URLCache(memoryCapacity: 4 * 1024 * 1024, diskCapacity: 40 * 1024 * 1024)

MainActor.assumeIsolated { controller?.reposition() }
        }

        // Small menu bar icon so the app can be reached (it has no Dock icon).
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength) // as wide as the icon, like the others
        item.button?.image = Self.menuBarIcon()
        let menu = NSMenu()
        let prefs = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        prefs.target = self
        menu.addItem(prefs)
        let guide = NSMenuItem(title: "Welcome Guide…", action: #selector(openWelcome), keyEquivalent: "")
        guide.target = self
        menu.addItem(guide)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Macustomize", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        statusItem = item

        // First launch ever: a short guide to set it up, which also shows the app did open
        // (on a full menu bar its icon can hide behind the notch).
        if !UserDefaults.standard.bool(forKey: "welcomed") {
            UserDefaults.standard.set(true, forKey: "welcomed")
            controller.openWelcome()
        }
    }

    /// Opening the app again (Finder, Launchpad, Spotlight) while it runs shows Settings,
    /// since it has no window or Dock icon of its own.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        controller?.openSettings()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        controller?.willQuit()
    }

    @objc private func openSettings() {
        controller?.openSettings()
    }

    @objc private func openWelcome() {
        controller?.openWelcome()
    }
}
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}

extension AppDelegate {
    /// The island drawn as an outline (flat top like the notch, rounded bottom) with music bars inside.
    /// A template image, so macOS tints it like every other menu bar icon (light, dark, tinted).
    static func menuBarIcon() -> NSImage {
        let img = NSImage(size: NSSize(width: 22, height: 18), flipped: false) { _ in
            // Matches the app icon: a rounded screen with the notch, and three sliders inside.
            NSColor.black.set()
            let lw: CGFloat = 1.4 // line kept inside the canvas
            let screen = NSRect(x: 1 + lw / 2, y: 1.5 + lw / 2, width: 20 - lw, height: 15 - lw)
            let outline = NSBezierPath(roundedRect: screen, xRadius: 3.4, yRadius: 3.4)
            outline.lineWidth = lw
            outline.stroke()
            // the notch, hanging from the top edge
            let nw: CGFloat = 5.4, nh: CGFloat = 2.2
            NSBezierPath(roundedRect: NSRect(x: 11 - nw / 2, y: screen.maxY - nh, width: nw, height: nh + 1), xRadius: 1.2, yRadius: 1.2).fill()
            // sliders: a faint track, the filled part below the knob, and the knob
            let bottom: CGFloat = 4.4, top: CGFloat = 11.2
            for (x, level) in [(6.4, 0.72), (11.0, 0.25), (15.6, 0.5)] as [(CGFloat, CGFloat)] {
                NSColor.black.withAlphaComponent(0.4).set()
                NSBezierPath(roundedRect: NSRect(x: x - 0.55, y: bottom, width: 1.1, height: top - bottom), xRadius: 0.55, yRadius: 0.55).fill()
                let ky = bottom + (top - bottom) * level
                NSColor.black.set()
                NSBezierPath(roundedRect: NSRect(x: x - 0.75, y: bottom, width: 1.5, height: ky - bottom), xRadius: 0.75, yRadius: 0.75).fill()
                let r: CGFloat = 1.6
                NSBezierPath(ovalIn: NSRect(x: x - r, y: ky - r, width: r * 2, height: r * 2)).fill()
            }
            return true
        }
        img.isTemplate = true
        img.accessibilityDescription = "Macustomize"
        return img
    }
}
