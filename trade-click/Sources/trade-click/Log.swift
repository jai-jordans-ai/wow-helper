import Foundation

enum Log {
    enum Level: String {
        case debug = "DEBUG"
        case info = "INFO "
        case warn = "WARN "
        case error = "ERROR"
    }

    nonisolated(unsafe) static var verbose = false

    private static let lock = NSLock()
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return f
    }()

    static func write(_ level: Level, _ message: String) {
        if level == .debug && !verbose { return }
        lock.lock()
        defer { lock.unlock() }
        let line = "[\(formatter.string(from: Date()))] \(level.rawValue) \(message)\n"
        let handle = (level == .error || level == .warn) ? stderr : stdout
        fputs(line, handle)
        fflush(handle)
    }

    /// A status line with no date stamp. Used for the once-a-second countdown.
    static func plain(_ message: String) {
        lock.lock()
        defer { lock.unlock() }
        fputs(message + "\n", stdout)
        fflush(stdout)
    }

    static func debug(_ m: String) { write(.debug, m) }
    static func info(_ m: String) { write(.info, m) }
    static func warn(_ m: String) { write(.warn, m) }
    static func error(_ m: String) { write(.error, m) }
}
