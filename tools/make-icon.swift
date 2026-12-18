// Draws the Macustomize app icon and writes Resources/AppIcon.icns.
// Run: swift tools/make-icon.swift
import AppKit

func draw(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px)
    let inset = s * 0.09
    let rect = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let u = rect.width
    let tile = NSBezierPath(roundedRect: rect, xRadius: u * 0.225, yRadius: u * 0.225)

    // A soft drop shadow under the tile.
    NSGraphicsContext.saveGraphicsState()
    let sh = NSShadow()
    sh.shadowColor = NSColor.black.withAlphaComponent(0.35)
    sh.shadowBlurRadius = s * 0.025
    sh.shadowOffset = NSSize(width: 0, height: -s * 0.012)
    sh.set()
    NSColor.black.setFill()
    tile.fill()
    NSGraphicsContext.restoreGraphicsState()

    // Vivid tile: magenta into violet into electric blue.
    NSGradient(colors: [NSColor(red: 1.0, green: 0.36, blue: 0.62, alpha: 1),
                        NSColor(red: 0.56, green: 0.3, blue: 0.98, alpha: 1),
                        NSColor(red: 0.16, green: 0.55, blue: 1.0, alpha: 1)])!
        .draw(in: tile, angle: -50)
    // A glossy sheen across the top half.
    NSGraphicsContext.saveGraphicsState()
    tile.addClip()
    NSGradient(colors: [NSColor.white.withAlphaComponent(0.22), NSColor.white.withAlphaComponent(0)])!
        .draw(in: NSRect(x: rect.minX, y: rect.midY, width: u, height: u / 2), angle: -90)
    NSGraphicsContext.restoreGraphicsState()

    // The Mac's screen, with the notch at the top.
    let screen = NSRect(x: rect.minX + u * 0.15, y: rect.minY + u * 0.17, width: u * 0.7, height: u * 0.62)
    let screenPath = NSBezierPath(roundedRect: screen, xRadius: u * 0.07, yRadius: u * 0.07)
    NSGraphicsContext.saveGraphicsState()
    let sh2 = NSShadow()
    sh2.shadowColor = NSColor(red: 0.1, green: 0.02, blue: 0.3, alpha: 0.45)
    sh2.shadowBlurRadius = s * 0.03
    sh2.shadowOffset = NSSize(width: 0, height: -s * 0.015)
    sh2.set()
    NSColor(red: 0.07, green: 0.06, blue: 0.12, alpha: 1).setFill()
    screenPath.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(colors: [NSColor(red: 0.16, green: 0.14, blue: 0.26, alpha: 1), NSColor(red: 0.06, green: 0.05, blue: 0.1, alpha: 1)])!
        .draw(in: screenPath, angle: -90)
    NSColor.white.withAlphaComponent(0.16).setStroke()
    screenPath.lineWidth = max(1, u * 0.008)
    screenPath.stroke()

    let notchW = u * 0.2, notchH = u * 0.055
    let notch = NSBezierPath(roundedRect: NSRect(x: screen.midX - notchW / 2, y: screen.maxY - notchH, width: notchW, height: notchH + u * 0.03),
                             xRadius: notchH * 0.55, yRadius: notchH * 0.55)
    NSGraphicsContext.saveGraphicsState()
    screenPath.addClip() // hangs down from the top edge, inside the screen
    NSColor.black.setFill()
    notch.fill()
    NSGraphicsContext.restoreGraphicsState()

    // Three sliders: the "customize" part.
    let knobColors: [(NSColor, NSColor)] = [
        (NSColor(red: 1.0, green: 0.42, blue: 0.68, alpha: 1), NSColor(red: 0.9, green: 0.2, blue: 0.5, alpha: 1)),
        (NSColor(red: 1.0, green: 0.78, blue: 0.3, alpha: 1), NSColor(red: 0.98, green: 0.55, blue: 0.12, alpha: 1)),
        (NSColor(red: 0.35, green: 0.95, blue: 0.9, alpha: 1), NSColor(red: 0.1, green: 0.7, blue: 0.85, alpha: 1)),
    ]
    let levels: [CGFloat] = [0.68, 0.3, 0.52]
    let trackTop = screen.maxY - u * 0.13, trackBottom = screen.minY + u * 0.09
    let trackW = u * 0.04
    for i in 0..<3 {
        let x = screen.minX + screen.width * (0.25 + 0.25 * CGFloat(i))
        let track = NSRect(x: x - trackW / 2, y: trackBottom, width: trackW, height: trackTop - trackBottom)
        NSColor.white.withAlphaComponent(0.14).setFill()
        NSBezierPath(roundedRect: track, xRadius: trackW / 2, yRadius: trackW / 2).fill()
        let ky = trackBottom + (trackTop - trackBottom) * levels[i]
        // The filled part below the knob glows in the knob's colour.
        let fill = NSRect(x: track.minX, y: trackBottom, width: trackW, height: ky - trackBottom)
        knobColors[i].1.withAlphaComponent(0.9).setFill()
        NSBezierPath(roundedRect: fill, xRadius: trackW / 2, yRadius: trackW / 2).fill()
        let kd = u * 0.12
        let knob = NSRect(x: x - kd / 2, y: ky - kd / 2, width: kd, height: kd)
        NSGraphicsContext.saveGraphicsState()
        let g = NSShadow()
        g.shadowColor = knobColors[i].0.withAlphaComponent(0.8)
        g.shadowBlurRadius = s * 0.03
        g.set()
        knobColors[i].1.setFill()
        NSBezierPath(ovalIn: knob).fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGradient(colors: [knobColors[i].0, knobColors[i].1])!.draw(in: NSBezierPath(ovalIn: knob), angle: -90)
        NSColor.white.withAlphaComponent(0.7).setFill()
        NSBezierPath(ovalIn: NSRect(x: knob.minX + kd * 0.22, y: knob.midY + kd * 0.05, width: kd * 0.3, height: kd * 0.2)).fill()
    }

    // A sparkle in the top-right corner.
    func sparkle(_ c: NSPoint, _ r: CGFloat) {
        let p = NSBezierPath()
        for k in 0..<8 {
            let a = CGFloat(k) * .pi / 4 + .pi / 2
            let rr = k % 2 == 0 ? r : r * 0.22
            let q = NSPoint(x: c.x + cos(a) * rr, y: c.y + sin(a) * rr)
            k == 0 ? p.move(to: q) : p.line(to: q)
        }
        p.close()
        NSColor.white.setFill()
        p.fill()
    }
    sparkle(NSPoint(x: rect.maxX - u * 0.13, y: rect.maxY - u * 0.12), u * 0.075)
    sparkle(NSPoint(x: rect.maxX - u * 0.24, y: rect.maxY - u * 0.07), u * 0.032)

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

if CommandLine.arguments.count > 1 { // preview: swift tools/make-icon.swift out.png
    try! draw(512).write(to: URL(fileURLWithPath: CommandLine.arguments[1])); exit(0)
}
let fm = FileManager.default
let set = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("AppIcon.iconset")
try? fm.removeItem(at: set)
try! fm.createDirectory(at: set, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try! draw(base).write(to: set.appendingPathComponent("icon_\(base)x\(base).png"))
    try! draw(base * 2).write(to: set.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", set.path, "-o", "Resources/AppIcon.icns"]
try! p.run()
p.waitUntilExit()
print(p.terminationStatus == 0 ? "Wrote Resources/AppIcon.icns" : "iconutil failed")
