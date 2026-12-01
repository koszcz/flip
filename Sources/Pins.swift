import AppKit

/// Apps and Herdr instances you pinned with Command+P.
///
/// Pinned rows come first in the switcher, in the order you pinned them,
/// so each one keeps its number: the first pin is always Command+1.
/// A pin is an app's bundle identifier, or "herdr:<instance>" for a Herdr window.
/// Flip keeps the list in its user defaults.
enum Pins {
    private static let key = "pinned"
    private static let herdrPrefix = "herdr:"

    static var all: [String] {
        get { UserDefaults.standard.stringArray(forKey: key) ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    /// Pins the app when it is not pinned, and unpins it when it is.
    static func toggle(_ pin: String) {
        guard !pin.isEmpty else { return }
        if all.contains(pin) {
            all.removeAll { $0 == pin }
        } else {
            all.append(pin)
        }
    }

    static func pin(window: WindowRef, herdr: HerdrInstance?) -> String {
        if let herdr { return herdrPrefix + herdr.id }
        return window.app.bundleIdentifier ?? ""
    }

    /// The Herdr instance a pin names, or nil when it names an app.
    static func herdrInstance(_ pin: String) -> String? {
        pin.hasPrefix(herdrPrefix) ? String(pin.dropFirst(herdrPrefix.count)) : nil
    }

    /// Where the pinned app is installed, or nil when it is gone.
    static func appURL(_ pin: String) -> URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: herdrInstance(pin) == nil ? pin : Herdr.bundleID)
    }

    /// Whether the pinned app runs. A pinned Herdr instance with no window counts as not running.
    static func isRunning(_ pin: String) -> Bool {
        guard herdrInstance(pin) == nil else { return false }
        return !NSRunningApplication.runningApplications(withBundleIdentifier: pin).isEmpty
    }

    /// Starts the pinned app, or brings it forward when it runs without windows.
    /// Most apps open a new window then.
    static func open(_ pin: String) {
        if let instance = herdrInstance(pin) {
            Herdr.open(instance: instance)
        } else if let url = appURL(pin) {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }
}
