import AppKit
import Darwin
import OSLog
import UniformTypeIdentifiers

/// Builds a plain-text diagnostics report (state snapshot + event log + this process's
/// unified-log entries) and saves it where the user chooses.
@MainActor
enum Diagnostics {
    static func export(captureState: () -> String) {
        let panel = NSSavePanel()
        let stamp = Date().formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false))
            .replacingOccurrences(of: ":", with: "-")
        panel.nameFieldStringValue = "Bluetooth Control Diagnostics \(stamp).txt"
        panel.allowedContentTypes = [.plainText]
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let state = captureState()
        Task.detached(priority: .utility) {
            let report = buildReport(state: state)
            do {
                try writeReport(report, to: url)
                await MainActor.run { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            } catch {
                Log.core.error("Diagnostics export failed: \(error.localizedDescription, privacy: .private)")
                await MainActor.run {
                    let alert = NSAlert()
                    alert.alertStyle = .warning
                    alert.messageText = "Couldn’t save diagnostics"
                    alert.informativeText = "Try exporting again and choose a folder you can write to."
                    _ = alert.runModal()
                }
            }
        }
    }

    nonisolated static func writeReport(_ report: String, to url: URL) throws {
        let temporaryURL = url.deletingLastPathComponent().appendingPathComponent(".bluetooth-diagnostics-\(UUID())")
        let descriptor = open(temporaryURL.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { try? FileManager.default.removeItem(at: temporaryURL) }

        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        try handle.write(contentsOf: Data(report.utf8))
        try handle.close()
        // Publish only after the whole owner-only file is written and closed.
        guard rename(temporaryURL.path, url.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    nonisolated private static func buildReport(state: String) -> String {
        let info = Bundle.main.infoDictionary
        let version = "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
        var out = """
        Bluetooth Control diagnostics
        Generated: \(Date().formatted(.iso8601))
        App: \(version)
        macOS: \(ProcessInfo.processInfo.operatingSystemVersionString)

        Device identifiers are anonymous references that can change when the app restarts. Legacy event logs are omitted.

        == State ==
        \(DiagnosticPrivacy.redactAddresses(state))

        == Anonymous event log ==

        """
        let events = EventLog.snapshot()
        out += events.isEmpty ? "(no readable event records)\n" : DiagnosticPrivacy.redactAddresses(events)
        out += "\n== Unified log, this process since launch (subsystem \(Log.subsystem)) ==\n"
        out += unifiedLogEntries()
        out += """

        == For system-side context run ==
        log show --last 1d --style compact --predicate 'subsystem == "\(Log.subsystem)"'
        log show --last 1d --style compact --predicate 'process == "bluetoothd" AND (eventMessage CONTAINS "ACL connected" OR eventMessage CONTAINS "ACL disconnected")'

        """
        return out
    }

    nonisolated private static func unifiedLogEntries() -> String {
        do {
            let store = try OSLogStore(scope: .currentProcessIdentifier)
            let predicate = NSPredicate(format: "subsystem == %@", Log.subsystem)
            let entries = try store.getEntries(matching: predicate)
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            formatter.timeZone = .current
            var lines: [String] = []
            for case let entry as OSLogEntryLog in entries {
                lines.append("\(formatter.string(from: entry.date)) [\(entry.category)] \(DiagnosticPrivacy.redactAddresses(entry.composedMessage))")
            }
            return lines.joined(separator: "\n") + "\n"
        } catch {
            return "(unavailable: \(error.localizedDescription))\n"
        }
    }
}
