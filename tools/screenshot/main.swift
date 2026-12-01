import AppKit

// Draws docs/screenshot.png: the switcher with sample windows, on a plain backdrop.
// It uses Flip's own list view, so the picture follows the code.
// Run tools/make-screenshot.sh to build and run it.
//
// Arguments: the PNG to write, then an optional folder of <name>.svg icons
// for the sample Herdr windows (default: ~/.config/flip/icons).

extension Item {
    init(title: String, detail: String, icon: NSImage?, badge: String? = nil, badgeColor: NSColor = .secondaryLabelColor) {
        (self.title, self.detail) = Item.labels(app: detail, window: title)
        self.icon = icon
        self.badge = badge
        self.badgeColor = badgeColor
        pin = ""
        // The list view never reads the window. Any value will do.
        window = WindowRef(element: AXUIElementCreateSystemWide(), id: 0, app: .current, title: title, minimized: false)
    }
}

func appIcon(_ bundleID: String) -> NSImage? {
    NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID).map { NSWorkspace.shared.icon(forFile: $0.path) }
}

MainActor.assumeIsolated {
    let arguments = CommandLine.arguments
    guard arguments.count >= 2 else {
        FileHandle.standardError.write(Data("usage: screenshot <output.png> [icons folder]\n".utf8))
        exit(2)
    }
    let output = URL(fileURLWithPath: arguments[1])
    let iconsFolder = arguments.count > 2 ? arguments[2] : Herdr.iconsFolder

    func herdrIcon(_ name: String) -> NSImage? {
        NSImage(contentsOfFile: "\(iconsFolder)/\(name).svg") ?? appIcon(Herdr.bundleID)
            ?? NSWorkspace.shared.icon(for: .application)
    }

    let items = [
        Item(title: "flip — zsh", detail: "Terminal", icon: appIcon("com.apple.Terminal")),
        Item(title: "Accessibility | Apple Developer Documentation", detail: "Safari", icon: appIcon("com.apple.Safari")),
        Item(title: "dot", detail: "Herdr", icon: herdrIcon("dot"), badge: "working", badgeColor: .systemBlue),
        Item(title: "Weekend plans", detail: "Notes", icon: appIcon("com.apple.Notes")),
        Item(title: "hollow", detail: "Herdr", icon: herdrIcon("hollow"), badge: "blocked", badgeColor: .systemOrange),
        Item(title: "November 2026", detail: "Calendar", icon: appIcon("com.apple.iCal")),
        Item(title: "Inbox", detail: "Mail", icon: appIcon("com.apple.mail"), badge: "minimized"),
        Item(title: "Downloads", detail: "Finder", icon: appIcon("com.apple.finder")),
        Item(title: "Music", detail: "Music", icon: appIcon("com.apple.Music"), badge: "hidden"),
    ]

    let dark = NSAppearance(named: .darkAqua)!
    let list = ListView()
    list.appearance = dark
    list.items = items
    list.pinnedCount = 2
    list.selected = 1

    let canvas = NSSize(width: 960, height: 600)
    let scale = 2
    let panel = NSRect(x: (canvas.width - 720) / 2, y: (canvas.height - list.preferredHeight) / 2,
                       width: 720, height: list.preferredHeight)
    list.frame = NSRect(origin: .zero, size: panel.size)

    func bitmap(_ size: NSSize) -> NSBitmapImageRep {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale,
                                   pixelsHigh: Int(size.height) * scale, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = size
        return rep
    }

    let image = bitmap(canvas)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
    dark.performAsCurrentDrawingAppearance {
        // A dusk sky stands in for the desktop.
        let sky = NSGradient(colors: [
            NSColor(srgbRed: 0.11, green: 0.12, blue: 0.29, alpha: 1),
            NSColor(srgbRed: 0.36, green: 0.23, blue: 0.47, alpha: 1),
            NSColor(srgbRed: 0.89, green: 0.52, blue: 0.42, alpha: 1),
        ])!
        sky.draw(in: NSRect(origin: .zero, size: canvas), angle: -70)

        // The real panel blurs what is behind it. A dark, see-through fill comes close.
        let shape = NSBezierPath(roundedRect: panel, xRadius: 14, yRadius: 14)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.5)
        shadow.shadowBlurRadius = 40
        shadow.shadowOffset = NSSize(width: 0, height: -14)
        shadow.set()
        NSColor(srgbRed: 0.12, green: 0.12, blue: 0.14, alpha: 0.88).setFill()
        shape.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSColor.white.withAlphaComponent(0.14).setStroke()
        shape.lineWidth = 1
        shape.stroke()


        // The list view counts from its top left corner, so turn the page over for it.
        guard let page = NSGraphicsContext.current?.cgContext else { return }
        page.saveGState()
        page.translateBy(x: panel.minX, y: panel.maxY)
        page.scaleBy(x: 1, y: -1)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: page, flipped: true)
        list.draw(list.bounds)
        page.restoreGState()
    }
    NSGraphicsContext.restoreGraphicsState()

    guard let png = image.representation(using: .png, properties: [:]) else { exit(1) }
    do {
        try png.write(to: output)
    } catch {
        FileHandle.standardError.write(Data("could not write \(output.path): \(error.localizedDescription)\n".utf8))
        exit(1)
    }
    print("Wrote \(output.path)")
}
