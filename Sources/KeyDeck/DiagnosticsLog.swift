import Foundation

/// Ultra-lightweight rotating lifecycle log (max ~160 KB) for diagnosing sleep/wake, lock/unlock,
/// Secure Input, and CGEventTap self-healing events. Never logs typed characters or keystroke content.
final class DiagnosticsLog: @unchecked Sendable {
    static let shared = DiagnosticsLog()

    private let queue = DispatchQueue(label: "com.local.keydeck.diaglog", qos: .utility)
    private let logURL: URL
    private let maxBytes: UInt64 = 160 * 1024
    private let formatter: ISO8601DateFormatter

    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        let dir = appSupport.appendingPathComponent("KeyDeck", isDirectory: true)
        self.logURL = dir.appendingPathComponent("diagnostics.log")
        self.formatter = ISO8601DateFormatter()
        self.formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    }

    func log(_ message: String) {
        let ts = formatter.string(from: Date())
        let line = "[\(ts)] \(message)\n"
        let url = logURL
        let limit = maxBytes

        queue.async {
            let dir = url.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

            if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
               let size = attrs[.size] as? UInt64,
               size > limit {
                // Keep tail half when rotating
                if let data = try? Data(contentsOf: url), data.count > Int(limit / 2) {
                    let tail = data.suffix(Int(limit / 2))
                    try? tail.write(to: url, options: .atomic)
                }
            }

            guard let data = line.data(using: .utf8) else { return }
            if FileManager.default.fileExists(atPath: url.path),
               let handle = try? FileHandle(forWritingTo: url) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
            } else {
                try? data.write(to: url, options: .atomic)
            }
        }
    }
}
