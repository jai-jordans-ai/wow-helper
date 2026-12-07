import Foundation

enum Log {
    enum Level: String {
        case info = "INFO "
        case warn = "WARN "
        case error = "ERROR"
    }

    private static let lock = NSLock()
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return f
    }()

    static func write(_ level: Level, _ message: String) {
        lock.lock()
        defer { lock.unlock() }
        let line = "[\(formatter.string(from: Date()))] \(level.rawValue) \(message)\n"
        let handle = (level == .error || level == .warn) ? stderr : stdout
        fputs(line, handle)
        fflush(handle)
    }

    static func info(_ m: String) { write(.info, m) }
    static func warn(_ m: String) { write(.warn, m) }
    static func error(_ m: String) { write(.error, m) }
}
