import Foundation

/// Small log file, so a problem on another Mac can be checked.
/// Path: ~/Library/Logs/MrBeanReminders.log
/// Only the last day is kept. Older lines are dropped.
enum AppLog {
    static let url: URL = {
        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory())
        let logs = library.appendingPathComponent("Logs", isDirectory: true)
        try? FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        return logs.appendingPathComponent("MrBeanReminders.log")
    }()

    private static let lock = NSLock()
    /// One day of log lines.
    private static let keep: TimeInterval = 24 * 60 * 60
    /// Even a busy day stops here, so the file stays small.
    private static let maxLines = 5000
    /// Trim after this many new lines, so the file never grows past one day.
    private static let trimEvery = 200
    private static var written = 0

    private static let parser: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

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
        written += 1
        if written % trimEvery == 0 {
            trimFile(url, now: Date(), keep: keep)
        }
    }

    /// At launch: drop the lines that are older than one day.
    static func trimIfNeeded() {
        lock.lock()
        defer { lock.unlock() }
        trimFile(url, now: Date(), keep: keep)
    }

    /// Keeps only the lines newer than `keep` before `now`. Returns how many stay.
    @discardableResult
    static func trimFile(_ file: URL, now: Date, keep: TimeInterval = 24 * 60 * 60) -> Int {
        guard let text = try? String(contentsOf: file, encoding: .utf8), !text.isEmpty else { return 0 }
        let cutoff = now.addingTimeInterval(-keep)
        var kept: [Substring] = []
        var keepLine = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            if let date = stampDate(line) { keepLine = date >= cutoff }
            if keepLine { kept.append(line) }
        }
        if kept.count > maxLines { kept = Array(kept.suffix(maxLines)) }
        let newText = kept.isEmpty ? "" : kept.joined(separator: "\n") + "\n"
        if newText != text {
            try? Data(newText.utf8).write(to: file, options: .atomic)
        }
        return kept.count
    }

    /// The time at the start of a line, as written by `write`.
    private static func stampDate(_ line: Substring) -> Date? {
        guard line.hasPrefix("["), let end = line.firstIndex(of: "]") else { return nil }
        let text = line[line.index(after: line.startIndex)..<end]
        return parser.date(from: String(text))
    }
}
