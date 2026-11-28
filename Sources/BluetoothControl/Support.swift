import Foundation
import os
import Darwin

/// Unified logging. View with:
///   log stream --predicate 'subsystem == "io.github.dzmitrytarashkevich.bluetoothcontrol"'
/// Diagnostic events use `.notice` (or higher) so they persist in `log show`.
enum Log {
    static let subsystem = "io.github.dzmitrytarashkevich.bluetoothcontrol"
    static let core = Logger(subsystem: subsystem, category: "core")
    static let connect = Logger(subsystem: subsystem, category: "connect")
    static let policy = Logger(subsystem: subsystem, category: "policy")
    static let battery = Logger(subsystem: subsystem, category: "battery")
}

let log = Log.core

/// Session-anonymous diagnostics. Legacy events.log files are never included in exports.
enum EventLog {
    static let directory = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Logs/Bluetooth Control", isDirectory: true)
    static let url = ProcessInfo.processInfo.environment["BTGATE_LOGFILE"]
        .map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
        ?? directory.appendingPathComponent("events-v2.log")
    private static let writer = EventLogWriter(url: url,
        privateDirectory: ProcessInfo.processInfo.environment["BTGATE_LOGFILE"] == nil)
    static func append(_ message: String) { writer.append(message) }
    static func flush() { writer.flush() }
    static func snapshot() -> String { writer.snapshot() }
}

/// The formatter and file lifecycle are used only on this writer's serial queue.
final class EventLogWriter: @unchecked Sendable {
    private let url: URL
    private let privateDirectory: Bool
    private let queue = DispatchQueue(label: "\(Log.subsystem).eventlog")
    private let formatter = ISO8601DateFormatter()
    private let maxBytes = 2 * 1024 * 1024
    private let maxMessageBytes = 32_768
    private var rotatedURL: URL { url.deletingPathExtension().appendingPathExtension("1.log") }

    init(url: URL, privateDirectory: Bool) {
        self.url = url
        self.privateDirectory = privateDirectory
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    }

    func append(_ message: String) {
        let date = Date()
        let anonymous = DiagnosticPrivacy.redactAddresses(message)
        queue.async { [self] in
            let fm = FileManager.default
            let directory = url.deletingLastPathComponent()
            try? fm.createDirectory(at: directory, withIntermediateDirectories: true,
                                    attributes: [.posixPermissions: 0o700])
            if privateDirectory { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path) }
            if let size = (try? fm.attributesOfItem(atPath: url.path)[.size]) as? Int, size > maxBytes {
                try? fm.removeItem(at: rotatedURL)
                try? fm.moveItem(at: url, to: rotatedURL)
            }
            let descriptor = open(url.path, O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC, 0o600)
            guard descriptor >= 0 else { return }
            let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
            defer { try? handle.close() }
            guard isRegularFile(descriptor) else { return }
            _ = fchmod(descriptor, 0o600)
            let message = String(decoding: anonymous.utf8.prefix(maxMessageBytes), as: UTF8.self)
            let line = "\(formatter.string(from: date))  \(message)\n"
            try? handle.write(contentsOf: Data(line.utf8))
        }
    }

    func flush() { queue.sync {} }

    func snapshot() -> String {
        queue.sync {
            [rotatedURL, url].compactMap(readLog).joined()
        }
    }

    private func readLog(at url: URL) -> String? {
        let descriptor = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        guard isRegularFile(descriptor) else { return nil }

        // Rotation happens before each append, so the last record may exceed the threshold.
        let limit = maxBytes + maxMessageBytes + 128
        guard let data = try? handle.read(upToCount: limit + 1) else { return nil }
        var text = String(decoding: data.prefix(limit), as: UTF8.self)
        if data.count > limit { text += "\n(event log truncated)\n" }
        return text
    }

    private func isRegularFile(_ descriptor: Int32) -> Bool {
        var info = stat()
        return fstat(descriptor, &info) == 0 && info.st_mode & S_IFMT == S_IFREG
    }
}

func fileLog(_ message: String) {
    EventLog.append(message)
}

/// Log a diagnostic event to both the unified log (at `.notice`) and the event file.
func logEvent(_ logger: Logger, _ message: String) {
    logger.notice("\(DiagnosticPrivacy.redactAddresses(message), privacy: .private)")
    EventLog.append(message)
}

/// Normalize a Bluetooth address to a stable key: lowercase, dash-separated.
/// IOBluetooth's `addressString` is already `xx-xx-xx-xx-xx-xx`, but we normalize
/// defensively so a device re-enumerated later always matches the blocklist.
func normalizeAddress(_ address: String?) -> String {
    (address ?? "").lowercased().replacingOccurrences(of: ":", with: "-")
}

/// Name to show in the UI. System Settings stores a user-assigned name that can differ
/// from the name the device advertises. A display name that is only the address is not
/// a rename (some devices report the address there and a real name as the advertised one).
func preferredDeviceName(advertised: String, display: String?, address: String) -> String {
    guard let display = display?.trimmingCharacters(in: .whitespacesAndNewlines), !display.isEmpty else {
        return advertised
    }
    if normalizeAddress(display) == normalizeAddress(address) { return advertised }
    return display
}
