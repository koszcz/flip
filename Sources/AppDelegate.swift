import AppKit
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var switcher: Switcher!
    private var hotKeys: HotKeys!
    private var statusItem: NSStatusItem!
    private var permissionItem: NSMenuItem!
    private var loginItem: NSMenuItem!
    private var permissionTimer: Timer?
    private var clickMonitor: Any?
    private var signalSources: [DispatchSourceSignal] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Apps that hang must not freeze the switcher.
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.25)

        switcher = Switcher()
        hotKeys = HotKeys(switcher: switcher)
        HotKeys.shared = hotKeys
        setUpMenu()

        // A click in another app closes the switcher.
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated {
                if self?.switcher.isOpen == true { self?.switcher.cancel() }
            }
        }

        let prompt = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        if AXIsProcessTrustedWithOptions(prompt), hotKeys.start() {
            takeOverCommandTab()
        } else {
            updateMenu(ready: false)
            waitForPermission()
        }
    }

    /// Starts the tap as soon as the Accessibility permission is granted.
    private func waitForPermission() {
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, AXIsProcessTrusted(), self.hotKeys.start() else { return }
                timer.invalidate()
                self.takeOverCommandTab()
            }
        }
    }

    /// Turns off the macOS app switcher while Flip runs, and back on when it quits.
    /// The macOS switcher stays off if Flip crashes, until Flip starts again or you log out.
    private func takeOverCommandTab() {
        Private.setNativeSwitcher(enabled: false)
        updateMenu(ready: true)
        for sig in [SIGTERM, SIGINT, SIGHUP] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler { NSApp.terminate(nil) }
            source.resume()
            signalSources.append(source)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        Private.setNativeSwitcher(enabled: true)
    }

    private func setUpMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(systemSymbolName: "rectangle.on.rectangle", accessibilityDescription: "Flip")

        let menu = NSMenu()
        let title = NSMenuItem(title: "Flip: ⌘⇥ switches windows", action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)
        permissionItem = NSMenuItem(title: "", action: #selector(openAccessibilitySettings), keyEquivalent: "")
        permissionItem.target = self
        menu.addItem(permissionItem)
        menu.addItem(.separator())
        loginItem = NSMenuItem(title: "Open at Login", action: #selector(toggleLogin), keyEquivalent: "")
        loginItem.target = self
        menu.addItem(loginItem)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Flip", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu
    }

    private func updateMenu(ready: Bool) {
        permissionItem.title = ready ? "Accessibility: allowed" : "Allow Accessibility access…"
        permissionItem.isEnabled = !ready
        statusItem.button?.appearsDisabled = !ready
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    /// Asks macOS again, which also puts Flip back in the Accessibility list
    /// after someone removed it there.
    @objc private func openAccessibilitySettings() {
        let prompt = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(prompt)
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        NSWorkspace.shared.open(url)
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            NSSound.beep()
        }
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }
}
