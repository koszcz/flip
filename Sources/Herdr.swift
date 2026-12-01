import AppKit

/// A coding agent running in a herdr-core terminal, from `hc ls --json`.
struct Agent: Decodable {
    let address: String
    let agent: String?
    let cwd: String?
    let state: String?
    let status: String?
}

/// One Herdr window: an instance with its own home folder, such as ~/.config/herdr-app-emr.
struct HerdrInstance {
    /// Its folder name without "herdr-app-" ("emr", "far-hollow", "dotfiles"), or "herdr" for the default one.
    let id: String
    /// The shell alias that opens it ("emr", "hollow", "dot"), else its folder name.
    let name: String
    /// The folders its spaces list, from folders.json. Empty means it lists everything.
    let folders: [String]

    func contains(_ agent: Agent) -> Bool {
        guard !folders.isEmpty else { return true }
        guard let cwd = agent.cwd else { return false }
        return folders.contains { cwd == $0 || cwd.hasPrefix($0 + "/") }
    }

    /// The most pressing status of its agents, or nil when they are all idle.
    func status(of agents: [Agent]) -> String? {
        let statuses = Set(agents.filter(contains).compactMap(\.status))
        return ["blocked", "done", "working"].first(where: statuses.contains)
    }
}

enum Herdr {
    static let bundleID = "dev.herdr.app"
    private static let hc = Shell.home + "/.local/bin/hc"
    private static let defaultHome = Shell.home + "/.config/herdr-app"

    private struct TerminalList: Decodable { let terminals: [Agent] }

    /// Live agents. Empty when herdr-core is not installed or not running.
    static func agents() -> [Agent] {
        guard let data = Shell.run(hc, ["ls", "--json"], timeout: 1.5),
              let list = try? JSONDecoder().decode(TerminalList.self, from: data) else { return [] }
        return list.terminals.filter { $0.state == "live" && $0.agent != nil }
    }

    private static var icons: [String: NSImage?] = [:]

    /// Where you keep your own icons, one <name>.svg for each instance.
    static let iconsFolder = Shell.home + "/.config/flip/icons"

    /// The instance's own icon, <name>.svg in the icons folder, or nil to use Herdr's.
    /// Flip reads each icon once, so restart Flip after you change one.
    static func icon(named name: String) -> NSImage? {
        if let cached = icons[name] { return cached }
        let image = NSImage(contentsOfFile: "\(iconsFolder)/\(name).svg")
        icons[name] = image
        return image
    }

    private static var cache: [pid_t: HerdrInstance] = [:]
    private static let lock = NSLock()

    /// The instance a Herdr process runs, read once from its HERDR_APP_HOME.
    /// Runs `ps` the first time, so call it off the main thread.
    static func instance(pid: pid_t) -> HerdrInstance {
        lock.lock()
        let cached = cache[pid]
        lock.unlock()
        if let cached { return cached }

        var home = defaultHome
        if let data = Shell.run("/bin/ps", ["eww", "-o", "command=", "-p", String(pid)]),
           let line = String(data: data, encoding: .utf8),
           let token = line.split(separator: " ").first(where: { $0.hasPrefix("HERDR_APP_HOME=") }) {
            home = String(token.dropFirst("HERDR_APP_HOME=".count))
        }
        let folderName = (home as NSString).lastPathComponent
        let instanceName = folderName.hasPrefix("herdr-app-") ? String(folderName.dropFirst("herdr-app-".count)) : "herdr"
        let instance = HerdrInstance(id: instanceName, name: displayName(instance: instanceName),
                                     folders: folders(home: home))

        lock.lock()
        cache[pid] = instance
        lock.unlock()
        return instance
    }

    /// The name a row shows for the instance: its alias, else its id.
    static func displayName(instance id: String) -> String {
        aliases()[id] ?? id
    }

    /// Opens the instance's window with `herdr-instance <id>`, or opens Herdr
    /// for the default instance or when that command is missing.
    static func open(instance id: String) {
        let command = Shell.home + "/.local/bin/herdr-instance"
        if id != "herdr", Shell.launch(command, [id]) { return }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    /// Instance name to alias, from lines like `alias dot="herdr-instance dotfiles"` in ~/.zshrc.
    private static func aliases() -> [String: String] {
        guard let text = try? String(contentsOfFile: Shell.home + "/.zshrc", encoding: .utf8) else { return [:] }
        var result: [String: String] = [:]
        let pattern = #/^\s*alias\s+([\w-]+)=["']herdr-instance\s+([\w-]+)["']/#
        for line in text.split(separator: "\n") {
            if let match = line.firstMatch(of: pattern) {
                result[String(match.2)] = String(match.1)
            }
        }
        return result
    }

    private static func folders(home: String) -> [String] {
        struct File: Decodable { let folders: [String] }
        guard let data = FileManager.default.contents(atPath: home + "/folders.json"),
              let file = try? JSONDecoder().decode(File.self, from: data) else { return [] }
        return file.folders.map { ($0 as NSString).expandingTildeInPath }
    }
}
