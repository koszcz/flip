import AppKit

/// What the switcher shows and what the keys do while it is open.
///
/// Command+Tab opens it on the previous window. Tab and Shift+Tab move.
/// Releasing Command switches. Typing a letter filters the list and keeps
/// the switcher open after Command is released: then Return switches and
/// Escape cancels. With Command held, Q twice quits the selected app, P pins or
/// unpins it, and 1 to 9 switch to the row at that position.
/// Pinned apps come first, so they keep their numbers.
@MainActor
final class Switcher {
    private(set) var isOpen = false
    private let panel = SwitcherPanel()
    private var windows: [WindowRef] = []
    private var herdr: [pid_t: HerdrInstance] = [:]
    private var agents: [Agent] = []
    private var all: [Item] = []
    private var shown: [Item] = []
    private var pinnedCount = 0

    private var selected = 0
    private var query = ""
    private var sticky = false
    private var reverse = false
    private var windowsLoaded = false
    private var commitWhenLoaded = false
    private var generation = 0
    /// The app that the next Command+Q quits. The first press only sets it.
    private var quitPending: pid_t?
    private var quitGeneration = 0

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
        self.reverse = reverse
        // Until the windows load, this counts the Tab presses. See placeSelection.
        selected = 0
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
                self.placeSelection()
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

    /// The first Command+Q asks to confirm on the selected row. A second Command+Q
    /// within two seconds quits that app. The switcher stays open without its windows.
    func quitSelectedApp() {
        guard windowsLoaded, shown.indices.contains(selected),
              let app = shown[selected].window?.app else { return }
        guard quitPending == app.processIdentifier else {
            quitPending = app.processIdentifier
            quitGeneration += 1
            let current = quitGeneration
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                guard let self, self.quitGeneration == current else { return }
                self.quitPending = nil
                self.sync()
            }
            sync()
            return
        }
        quitPending = nil
        app.terminate()
        windows.removeAll { $0.app.processIdentifier == app.processIdentifier }
        let keep = selected
        rebuild()
        selected = shown.isEmpty ? 0 : min(keep, shown.count - 1)
        sync()
    }

    /// Pins the selected row's app, or unpins it. The selection stays on the same row.
    func togglePinOfSelected() {
        guard windowsLoaded, shown.indices.contains(selected) else { return }
        let item = shown[selected]
        guard !item.pin.isEmpty else {
            NSSound.beep()
            return
        }
        Pins.toggle(item.pin)
        rebuild()
        if let index = shown.firstIndex(where: { $0.isSame(as: item) }) {
            selected = index
        } else {
            selected = min(selected, max(0, shown.count - 1))
        }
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
        guard let item else { return }
        if let window = item.window {
            Windows.focus(window)
        } else {
            Pins.open(item.pin)
        }
    }

    private func close() {
        isOpen = false
        quitPending = nil
        generation += 1
        panel.orderOut(nil)
    }

    private func select(_ index: Int) {
        selected = index
        sync()
    }

    /// Pinned apps first, in the order you pinned them, each with its front window.
    /// Then the other windows, front to back. Herdr windows carry their agents' status.
    private func rebuild() {
        var rest = windows.map { Item(window: $0, herdr: herdr[$0.app.processIdentifier], agents: agents) }
        var pinned: [Item] = []
        for pin in Pins.all {
            if let index = rest.firstIndex(where: { $0.pin == pin }) {
                var item = rest.remove(at: index)
                item.pinned = true
                pinned.append(item)
            } else if let item = Item(pin: pin) {
                pinned.append(item)
            }
        }
        all = pinned + rest
        pinnedCount = pinned.count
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

    /// Puts the selection on the window you used before this one, as Command+Tab does,
    /// or on the last row for Command+Shift+Tab. Then it moves by the Tab presses
    /// that came before the windows loaded.
    private func placeSelection() {
        guard query.isEmpty else { return }
        let steps = selected
        var start = 0
        if reverse {
            start = shown.count - 1
        } else if let current = windows.first {
            let previous = windows.count > 1 ? windows[1].id : nil
            start = shown.firstIndex { $0.window?.id == previous }
                ?? shown.firstIndex { $0.window?.id != current.id }
                ?? 0
        }
        selected = start + steps
        normalize()
        sync()
    }

    private func normalize() {
        let count = shown.count
        selected = count == 0 ? 0 : ((selected % count) + count) % count
    }

    private func sync() {
        let list = panel.list
        // Moving to another app's row cancels a pending quit.
        let selectedApp = shown.indices.contains(selected) ? shown[selected].window?.app.processIdentifier : nil
        if quitPending != selectedApp { quitPending = nil }
        list.confirmQuit = quitPending != nil
        list.items = shown
        list.query = query
        list.sticky = sticky
        list.pinnedCount = query.isEmpty ? pinnedCount : 0
        list.selected = shown.isEmpty ? 0 : max(0, min(selected, shown.count - 1))
        panel.fitHeight()
    }
}
