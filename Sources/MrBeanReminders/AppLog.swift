import Foundation

/// Small log file, so a problem on another Mac can be checked.
/// Path: ~/Library/Logs/MrBeanReminders.log
enum AppLog {
    static let url: URL = {
        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory())
        let logs = library.appendingPathComponent("Logs", isDirectory: true)
        try? FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        return logs.appendingPathComponent("MrBeanReminders.log")
    }()

    private static let lock = NSLock()

    static func write(_ message: String) {
        let stamp = ISO8601DateFormatter().string(from: Date())
        guard let data = ("[" + stamp + "] " + message + "\n").data(using: .utf8) else { return }
        lock.lock()
        defer { lock.unlock() }
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: url, options: .atomic)
        }
    }

    /// Keep the file small: start fresh on each launch if it grew.
    static func trimIfNeeded() {
        lock.lock()
        defer { lock.unlock() }
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attributes?[.size] as? Int) ?? 0
        if size > 300_000 {
            try? FileManager.default.removeItem(at: url)
        }
    }
}
