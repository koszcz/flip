import Foundation

/// Runs a command and returns what it printed, or nil when it fails or runs too long.
enum Shell {
    static let home = NSHomeDirectory()

    /// Starts a command without waiting for it. Returns false when it cannot start.
    @discardableResult
    static func launch(_ path: String, _ args: [String]) -> Bool {
        guard FileManager.default.isExecutableFile(atPath: path) else { return false }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        process.environment = environment()
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return false }
        return true
    }

    /// Flip's own environment, without Claude Code's variables and with a fixed PATH.
    /// When a Claude Code session starts Flip, Flip inherits that session's variables.
    /// A Herdr window that Flip opens would pass them on, and Claude Code in that
    /// window would then think it is a sub-session and save no transcript.
    private static func environment() -> [String: String] {
        var environment = ProcessInfo.processInfo.environment.filter { key, _ in
            !key.hasPrefix("CLAUDE")
        }
        environment["PATH"] = "\(home)/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        return environment
    }

    static func run(_ path: String, _ args: [String], env: [String: String] = [:], timeout: TimeInterval = 2) -> Data? {
        guard FileManager.default.isExecutableFile(atPath: path) else { return nil }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        var environment = environment()
        for (key, value) in env { environment[key] = value }
        process.environment = environment
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }

        let killer = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        killer.cancel()
        return process.terminationStatus == 0 ? data : nil
    }
}
