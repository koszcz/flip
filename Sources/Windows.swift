import AppKit
import ApplicationServices

/// One app window, as the Accessibility API sees it.
struct WindowRef {
    let element: AXUIElement
    let id: CGWindowID
    let app: NSRunningApplication
    let title: String
    let minimized: Bool
}

func axValue<T>(_ element: AXUIElement, _ attribute: String) -> T? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
    return value as? T
}

/// Private calls that AltTab and similar apps rely on. Each one falls back
/// to a public call when macOS no longer has it.
enum Private {
    private static let rtldDefault = UnsafeMutableRawPointer(bitPattern: -2)
    private static let skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)

    private static func symbol<T>(_ handle: UnsafeMutableRawPointer?, _ name: String, as: T.Type) -> T? {
        guard let handle, let pointer = dlsym(handle, name) else { return nil }
        return unsafeBitCast(pointer, to: T.self)
    }

    private typealias GetWindow = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
    private typealias GetProcess = @convention(c) (pid_t, UnsafeMutableRawPointer) -> OSStatus
    private typealias SetFront = @convention(c) (UnsafeMutableRawPointer, CGWindowID, UInt32) -> CGError
    private typealias PostEvent = @convention(c) (UnsafeMutableRawPointer, UnsafeMutableRawPointer) -> CGError

    private static let getWindow = symbol(rtldDefault, "_AXUIElementGetWindow", as: GetWindow.self)
    private static let getProcess = symbol(rtldDefault, "GetProcessForPID", as: GetProcess.self)
    private static let setFront = symbol(skyLight, "_SLPSSetFrontProcessWithOptions", as: SetFront.self)
    private static let postEvent = symbol(skyLight, "SLPSPostEventRecordTo", as: PostEvent.self)

    private typealias SetHotKeyEnabled = @convention(c) (Int32, Bool) -> CGError
    private static let setHotKeyEnabled = symbol(skyLight, "SLSSetSymbolicHotKeyEnabled", as: SetHotKeyEnabled.self)
        ?? symbol(skyLight, "CGSSetSymbolicHotKeyEnabled", as: SetHotKeyEnabled.self)

    /// Turns the macOS app switcher (Command+Tab, Command+Shift+Tab) off or on.
    /// It lasts until Flip turns it back on or you log out.
    static func setNativeSwitcher(enabled: Bool) {
        guard let setHotKeyEnabled else { return }
        _ = setHotKeyEnabled(1, enabled)
        _ = setHotKeyEnabled(2, enabled)
    }

    static func windowID(_ element: AXUIElement) -> CGWindowID {
        var id: CGWindowID = 0
        guard let getWindow, getWindow(element, &id) == .success else { return 0 }
        return id
    }

    /// Brings one window of an app to the front and makes it key.
    /// Returns false when the private calls are missing or fail.
    static func bringToFront(pid: pid_t, windowID: CGWindowID) -> Bool {
        guard windowID != 0, let getProcess, let setFront, let postEvent else { return false }
        var psn = [UInt32](repeating: 0, count: 2)
        return psn.withUnsafeMutableBytes { psnBytes -> Bool in
            guard let psnPointer = psnBytes.baseAddress,
                  getProcess(pid, psnPointer) == noErr,
                  setFront(psnPointer, windowID, 0x200) == .success
            else { return false }

            var record = [UInt8](repeating: 0, count: 0xf8)
            record[0x04] = 0xf8
            record[0x3a] = 0x10
            withUnsafeBytes(of: windowID) { idBytes in
                for (i, byte) in idBytes.enumerated() { record[0x3c + i] = byte }
            }
            for i in 0x20..<0x30 { record[i] = 0xff }
            for phase: UInt8 in [0x01, 0x02] {
                record[0x08] = phase
                record.withUnsafeMutableBytes { _ = postEvent(psnPointer, $0.baseAddress!) }
            }
            return true
        }
    }
}

enum Windows {
    /// Windows of the given apps, front to back. Minimized and hidden windows come last.
    static func list(apps: [NSRunningApplication]) -> [WindowRef] {
        let order = frontToBack()
        var ranked: [(rank: Int, window: WindowRef)] = []
        for app in apps {
            for window in windows(of: app) {
                let rank = order[window.id] ?? (1_000_000 + ranked.count)
                ranked.append((rank, window))
            }
        }
        return ranked.sorted { $0.rank < $1.rank }.map(\.window)
    }

    static func windows(of app: NSRunningApplication) -> [WindowRef] {
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        guard let elements: [AXUIElement] = axValue(axApp, kAXWindowsAttribute) else { return [] }
        return elements.compactMap { element in
            let subrole: String = axValue(element, kAXSubroleAttribute) ?? ""
            guard subrole == kAXStandardWindowSubrole || subrole == kAXDialogSubrole else { return nil }
            let title: String = axValue(element, kAXTitleAttribute) ?? ""
            return WindowRef(
                element: element,
                id: Private.windowID(element),
                app: app,
                title: title.isEmpty ? (app.localizedName ?? "Untitled") : title,
                minimized: axValue(element, kAXMinimizedAttribute) ?? false
            )
        }
    }

    /// Window number to position in the on-screen stack, 0 being the front.
    static func frontToBack() -> [CGWindowID: Int] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let info = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return [:] }
        var order: [CGWindowID: Int] = [:]
        for entry in info {
            guard (entry[kCGWindowLayer as String] as? Int) == 0,
                  let id = entry[kCGWindowNumber as String] as? CGWindowID else { continue }
            order[id] = order.count
        }
        return order
    }

    /// Process IDs that own on-screen windows, front to back.
    static func ownersFrontToBack() -> [pid_t] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let info = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return [] }
        return info.compactMap { entry in
            guard (entry[kCGWindowLayer as String] as? Int) == 0 else { return nil }
            return entry[kCGWindowOwnerPID as String] as? pid_t
        }
    }

    static func focus(_ window: WindowRef) {
        if window.app.isHidden { window.app.unhide() }
        if window.minimized {
            AXUIElementSetAttributeValue(window.element, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        }
        if !Private.bringToFront(pid: window.app.processIdentifier, windowID: window.id) {
            window.app.activate()
        }
        AXUIElementPerformAction(window.element, kAXRaiseAction as CFString)
    }

    /// Brings an app's front window forward, or just the app when it has none.
    static func focus(app: NSRunningApplication) {
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        if let main: AXUIElement = axValue(axApp, kAXMainWindowAttribute),
           let window = windows(of: app).first(where: { CFEqual($0.element, main) }) {
            focus(window)
        } else if let window = windows(of: app).first {
            focus(window)
        } else {
            app.activate()
        }
    }
}
