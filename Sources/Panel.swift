import AppKit

/// One row in the switcher: a window, or a pinned app that has no window.
/// The app name is the main label. The window title comes second.
/// A Herdr window shows its instance name ("emr", "hollow", "dot") as the window title,
/// and the most pressing status of the agents in its folders.
struct Item {
    let title: String
    let detail: String
    let icon: NSImage?
    let badge: String?
    let badgeColor: NSColor
    /// Nil for a pinned app that has no window. Choosing the row then opens the app.
    let window: WindowRef?
    /// What Command+P pins: the app, or the Herdr instance. Empty when the app cannot be pinned.
    let pin: String
    var pinned = false

    var searchText: String { "\(title) \(detail) \(badge ?? "")" }

    init(window: WindowRef, herdr: HerdrInstance?, agents: [Agent]) {
        self.window = window
        pin = Pins.pin(window: window, herdr: herdr)
        icon = herdr.flatMap { Herdr.icon(named: $0.name) } ?? window.app.icon
        if let herdr {
            (title, detail) = Item.labels(app: "Herdr", window: herdr.name)
            badge = herdr.status(of: agents)
        } else {
            (title, detail) = Item.labels(app: window.app.localizedName ?? "", window: window.title)
            badge = window.minimized ? "minimized" : (window.app.isHidden ? "hidden" : nil)
        }
        badgeColor = Item.color(of: badge)
    }

    /// A row for a pinned app or Herdr instance that has no window.
    /// Nil when the app is no longer installed.
    init?(pin: String) {
        guard let url = Pins.appURL(pin) else { return nil }
        self.pin = pin
        pinned = true
        window = nil
        let appIcon = NSWorkspace.shared.icon(forFile: url.path)
        if let instance = Pins.herdrInstance(pin) {
            let name = Herdr.displayName(instance: instance)
            (title, detail) = Item.labels(app: "Herdr", window: name)
            icon = Herdr.icon(named: name) ?? appIcon
        } else {
            let name = (FileManager.default.displayName(atPath: url.path) as NSString).deletingPathExtension
            (title, detail) = Item.labels(app: name, window: "")
            icon = appIcon
        }
        badge = Pins.isRunning(pin) ? "no windows" : "not running"
        badgeColor = Item.color(of: badge)
    }

    /// Whether two rows show the same window, or the same pinned app without a window.
    func isSame(as other: Item) -> Bool {
        if let window, let otherWindow = other.window { return window.id == otherWindow.id }
        return window == nil && other.window == nil && pin == other.pin
    }

    private static func color(of badge: String?) -> NSColor {
        switch badge {
        case "blocked": .systemOrange
        case "done": .systemGreen
        case "working": .systemBlue
        default: .secondaryLabelColor
        }
    }

    /// The row labels: the app name as the title and the window title as the detail.
    /// When the app has no name, the window title becomes the title.
    /// When the window title only repeats the app name, the detail stays empty.
    static func labels(app: String, window: String) -> (title: String, detail: String) {
        if app.isEmpty { return (window, "") }
        return (app, window == app ? "" : window)
    }
}

/// A floating panel that never takes the keyboard. Flip reads keys through its event tap.
final class SwitcherPanel: NSPanel {
    let list = ListView()

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 640, height: 200),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        level = .popUpMenu
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isFloatingPanel = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]

        let background = NSVisualEffectView()
        background.material = .hudWindow
        background.blendingMode = .behindWindow
        background.state = .active
        background.appearance = NSAppearance(named: .vibrantDark)
        background.wantsLayer = true
        background.layer?.cornerRadius = 14
        background.layer?.masksToBounds = true
        list.autoresizingMask = [.width, .height]
        background.addSubview(list)
        contentView = background
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    private var topEdge: CGFloat = 0

    /// Centers the panel on the screen under the mouse, a little above the middle.
    func present() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let area = screen?.visibleFrame else { return }
        let width = min(720, area.width - 80)
        let height = list.preferredHeight
        topEdge = area.midY + height / 2 + area.height * 0.1
        topEdge = min(topEdge, area.maxY - 20)
        setFrame(NSRect(x: area.midX - width / 2, y: topEdge - height, width: width, height: height), display: true)
        orderFrontRegardless()
    }

    /// Keeps the top edge in place while the list grows or shrinks.
    func fitHeight() {
        guard isVisible else { return }
        let height = list.preferredHeight
        setFrame(NSRect(x: frame.minX, y: topEdge - height, width: frame.width, height: height), display: true)
    }
}

final class ListView: NSView {
    var items: [Item] = [] { didSet { needsDisplay = true } }
    var selected = 0 { didSet { scrollToSelection(); needsDisplay = true } }
    var query = "" { didSet { needsDisplay = true } }
    var sticky = false { didSet { needsDisplay = true } }
    /// The number of pinned rows at the top. A line sets them apart from the rest.
    var pinnedCount = 0 { didSet { needsDisplay = true } }
    /// Whether the selected row asks you to press Command+Q again to quit its app.
    var confirmQuit = false { didSet { needsDisplay = true } }
    var onClick: ((Int) -> Void)?

    private let rowHeight: CGFloat = 38
    private let headerHeight: CGFloat = 46
    private let padding: CGFloat = 8
    private let maxRows = 12
    private var top = 0

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var visibleRows: Int { max(1, min(items.count, maxRows)) }

    private let dividerHeight: CGFloat = 13

    /// Whether the list has a divider: some rows are pinned and some are not.
    private var hasDivider: Bool { pinnedCount > 0 && pinnedCount < items.count }

    /// The visible row the divider sits above, or nil when it is scrolled out of view.
    private var dividerRow: Int? {
        let row = pinnedCount - top
        return hasDivider && row > 0 && row < visibleRows ? row : nil
    }

    /// The panel keeps room for the divider while you scroll, so its height stays put.
    var preferredHeight: CGFloat {
        headerHeight + CGFloat(visibleRows) * rowHeight + (hasDivider ? dividerHeight : 0) + padding * 2
    }

    /// The top of a visible row. Rows below the divider move down to make room for it.
    private func rowTop(_ row: Int) -> CGFloat {
        let gap = dividerRow.map { row >= $0 ? dividerHeight : 0 } ?? 0
        return headerHeight + padding + CGFloat(row) * rowHeight + gap
    }

    private func scrollToSelection() {
        let rows = visibleRows
        if selected < top { top = selected }
        if selected >= top + rows { top = selected - rows + 1 }
        top = max(0, min(top, max(0, items.count - rows)))
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let row = (0..<visibleRows).first(where: { point.y >= rowTop($0) && point.y < rowTop($0) + rowHeight })
        else { return }
        let index = top + row
        guard index < items.count else { return }
        onClick?(index)
    }

    override func draw(_ dirtyRect: NSRect) {
        drawHeader()
        NSColor.separatorColor.setFill()
        NSRect(x: 0, y: headerHeight - 1, width: bounds.width, height: 1).fill()

        if items.isEmpty {
            let text = query.isEmpty ? "No windows" : "No matches"
            draw(text, font: .systemFont(ofSize: 14), color: .secondaryLabelColor,
                 in: NSRect(x: 18, y: headerHeight + padding + 10, width: bounds.width - 36, height: 20))
            return
        }

        for row in 0..<visibleRows {
            let index = top + row
            guard index < items.count else { break }
            let rect = NSRect(x: padding, y: rowTop(row),
                              width: bounds.width - padding * 2, height: rowHeight)
            drawRow(items[index], number: index < 9 ? index + 1 : nil, in: rect, selected: index == selected)
        }

        if let row = dividerRow {
            NSColor.white.withAlphaComponent(0.2).setFill()
            NSRect(x: padding + 12, y: rowTop(row) - dividerHeight / 2 - 0.5,
                   width: bounds.width - padding * 2 - 24, height: 1).fill()
        }

        if items.count > visibleRows {
            let more = "\(top + 1)–\(top + visibleRows) of \(items.count)"
            draw(more, font: .systemFont(ofSize: 10), color: .tertiaryLabelColor,
                 in: NSRect(x: bounds.width - 120, y: bounds.height - 12, width: 108, height: 12), alignment: .right)
        }
    }

    private func drawHeader() {
        let hint = sticky ? "↩ switch   esc cancel" : "⌘1–9 pick   ⌘P pin   ⌘Q ⌘Q quit app   release ⌘ to switch"
        let hintWidth: CGFloat = 340
        draw(hint, font: .systemFont(ofSize: 11), color: .tertiaryLabelColor,
             in: NSRect(x: bounds.width - hintWidth - 18, y: 16, width: hintWidth, height: 16), alignment: .right)

        if let glass = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil) {
            let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
                .applying(.init(paletteColors: [.secondaryLabelColor]))
            glass.withSymbolConfiguration(config)?.draw(in: NSRect(x: 18, y: 15, width: 16, height: 16))
        }
        let text = query.isEmpty ? "Type to filter" : query
        draw(text, font: .systemFont(ofSize: 17, weight: query.isEmpty ? .regular : .medium),
             color: query.isEmpty ? .secondaryLabelColor : .labelColor,
             in: NSRect(x: 44, y: 12, width: bounds.width - hintWidth - 80, height: 24))
    }

    /// `number` is the Command+number key that picks the row: 1 to 9 for the first nine rows.
    private func drawRow(_ item: Item, number: Int?, in rect: NSRect, selected: Bool) {
        if selected {
            NSColor.controlAccentColor.withAlphaComponent(0.85).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 8, yRadius: 8).fill()
        }
        let numberWidth: CGFloat = 16
        if let number {
            draw(String(number), font: .monospacedDigitSystemFont(ofSize: 12, weight: .medium),
                 color: selected ? .white.withAlphaComponent(0.8) : .tertiaryLabelColor,
                 in: NSRect(x: rect.minX + 8, y: rect.midY - 8, width: numberWidth, height: 16), alignment: .center)
        }
        let iconX = rect.minX + 8 + numberWidth + 6
        let iconSize: CGFloat = 24
        item.icon?.draw(in: NSRect(x: iconX, y: rect.midY - iconSize / 2, width: iconSize, height: iconSize))

        var right = rect.maxX - 12
        let detailFont = NSFont.systemFont(ofSize: 12)
        let detailColor: NSColor = selected ? .white.withAlphaComponent(0.8) : .secondaryLabelColor
        let detailWidth = min(measure(item.detail, font: detailFont), rect.width * 0.6)
        if detailWidth > 0 {
            draw(item.detail, font: detailFont, color: detailColor,
                 in: NSRect(x: right - detailWidth, y: rect.midY - 8, width: detailWidth, height: 16), alignment: .right)
            right -= detailWidth + 10
        }

        let confirm = selected && confirmQuit
        if let badge = confirm ? "⌘Q again to quit" : item.badge {
            let font = NSFont.systemFont(ofSize: 11, weight: .semibold)
            let width = measure(badge, font: font) + 14
            let pill = NSRect(x: right - width, y: rect.midY - 9, width: width, height: 18)
            let fill: NSColor = confirm ? .systemRed
                : selected ? .white.withAlphaComponent(0.25) : item.badgeColor.withAlphaComponent(0.22)
            fill.setFill()
            NSBezierPath(roundedRect: pill, xRadius: 9, yRadius: 9).fill()
            draw(badge, font: font, color: selected ? .white : item.badgeColor,
                 in: pill.insetBy(dx: 7, dy: 2), alignment: .center)
            right -= width + 10
        }

        let titleX = iconX + iconSize + 12
        draw(item.title, font: .systemFont(ofSize: 14), color: selected ? .white : .labelColor,
             in: NSRect(x: titleX, y: rect.midY - 9, width: max(0, right - titleX), height: 18))
    }

    private func measure(_ text: String, font: NSFont) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    private func draw(_ text: String, font: NSFont, color: NSColor, in rect: NSRect, alignment: NSTextAlignment = .left) {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        style.alignment = alignment
        (text as NSString).draw(with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                                attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
    }
}
