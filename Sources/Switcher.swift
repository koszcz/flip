import AppKit

/// What the switcher shows and what the keys do while it is open.
///
/// Command+Tab opens it on the previous window. Tab and Shift+Tab move.
/// Releasing Command switches. Typing a letter filters the list and keeps
/// the switcher open after Command is released: then Return switches and
/// Escape cancels. With Command held, Q quits the selected app and 1 to 9
/// switch to the window at that position.
@MainActor
final class Switcher {
    private(set) var isOpen = false
    private let panel = SwitcherPanel()
    private var windows: [WindowRef] = []
    private var herdr: [pid_t: HerdrInstance] = [:]
    private var agents: [Agent] = []
    private var all: [Item] = []
    private var shown: [Item] = []

    private var selected = 0
    private var query = ""
    private var sticky = false
    private var windowsLoaded = false
    private var commitWhenLoaded = false
    private var generation = 0

    init() {
        panel.list.onClick = { [weak self] index in
            self?.select(index)
            self?.commit()
        }
    }

    func open(reverse: Bool) {
        isOpen = true
        sticky = false
        query = ""
        windowsLoaded = false
        commitWhenLoaded = false
        selected = reverse ? -1 : 1
        generation += 1
        let current = generation

        let apps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && $0.processIdentifier != getpid()
        }
        DispatchQueue.global(qos: .userInteractive).async { [weak self] in
            let windows = Windows.list(apps: apps)
            var herdr: [pid_t: HerdrInstance] = [:]
            for window in windows where window.app.bundleIdentifier == Herdr.bundleID {
                let pid = window.app.processIdentifier
                if herdr[pid] == nil { herdr[pid] = Herdr.instance(pid: pid) }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isOpen, self.generation == current else { return }
                self.windows = windows
                self.herdr = herdr
                self.windowsLoaded = true
                self.rebuild()
                if self.commitWhenLoaded { self.commit() }
            }
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let agents = Herdr.agents()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == current else { return }
                self.agents = agents
                if self.isOpen && self.windowsLoaded { self.rebuild() }
            }
        }
        // A quick Command+Tab switches without flashing the panel.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            guard let self, self.isOpen, self.generation == current else { return }
            self.panel.present()
        }
    }

    func move(_ step: Int) {
        selected += step
        if windowsLoaded { normalize() }
        sync()
    }

    func type(_ text: String) {
        sticky = true
        query += text
        refilter()
    }

    func deleteBackward() {
        guard !query.isEmpty else { return }
        query.removeLast()
        refilter()
    }

    func triggerReleased() {
        if !sticky { commit() }
    }

    /// Switches to the window at that position in the list, as Command+1 to 9 do.
    func commit(at index: Int) {
        guard windowsLoaded, shown.indices.contains(index) else { return }
        selected = index
        commit()
    }

    /// Quits the selected window's app, as Command+Q does in the macOS switcher.
    /// The switcher stays open without that app's windows.
    func quitSelectedApp() {
        guard windowsLoaded, shown.indices.contains(selected) else { return }
        let app = shown[selected].window.app
        app.terminate()
        windows.removeAll { $0.app.processIdentifier == app.processIdentifier }
        let keep = selected
        rebuild()
        selected = shown.isEmpty ? 0 : min(keep, shown.count - 1)
        sync()
    }

    func cancel() {
        close()
    }

    func commit() {
        guard windowsLoaded else {
            commitWhenLoaded = true
            return
        }
        let item = shown.indices.contains(selected) ? shown[selected] : nil
        close()
        if let item { Windows.focus(item.window) }
    }

    private func close() {
        isOpen = false
        generation += 1
        panel.orderOut(nil)
    }

    private func select(_ index: Int) {
        selected = index
        sync()
    }

    /// Windows front to back. Herdr windows carry their agents' status.
    private func rebuild() {
        all = windows.map { Item(window: $0, herdr: herdr[$0.app.processIdentifier], agents: agents) }
        if query.isEmpty {
            shown = all
            normalize()
            sync()
        } else {
            refilter()
        }
    }

    private func refilter() {
        if query.isEmpty {
            shown = all
        } else {
            shown = all.enumerated()
                .compactMap { offset, item in Fuzzy.score(query, item.searchText).map { (item, $0, offset) } }
                .sorted { ($0.1, -$0.2) > ($1.1, -$1.2) }
                .map(\.0)
        }
        selected = 0
        sync()
    }

    private func normalize() {
        let count = shown.count
        selected = count == 0 ? 0 : ((selected % count) + count) % count
    }

    private func sync() {
        let list = panel.list
        list.items = shown
        list.query = query
        list.sticky = sticky
        list.selected = shown.isEmpty ? 0 : max(0, min(selected, shown.count - 1))
        panel.fitHeight()
    }
}
