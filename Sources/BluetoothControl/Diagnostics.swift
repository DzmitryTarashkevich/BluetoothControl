import AppKit
import OSLog
import UniformTypeIdentifiers

/// Builds a plain-text diagnostics report (state snapshot + event log + this process's
/// unified-log entries) and saves it where the user chooses.
@MainActor
enum Diagnostics {
    static func export(state: String) {
        let panel = NSSavePanel()
        let stamp = Date().formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false))
            .replacingOccurrences(of: ":", with: "-")
        panel.nameFieldStringValue = "Bluetooth Control Diagnostics \(stamp).txt"
        panel.allowedContentTypes = [.plainText]
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        EventLog.flush()
        Task.detached(priority: .utility) {
            let report = buildReport(state: state)
            do {
                try report.write(to: url, atomically: true, encoding: .utf8)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
                await MainActor.run { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            } catch {
                Log.core.error("Diagnostics export failed: \(error.localizedDescription, privacy: .private)")
            }
        }
    }

    static func revealLogs() {
        EventLog.flush()
        let fm = FileManager.default
        if fm.fileExists(atPath: EventLog.url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([EventLog.url])
        } else {
            try? fm.createDirectory(at: EventLog.directory, withIntermediateDirectories: true)
            NSWorkspace.shared.open(EventLog.directory)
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

        Device identifiers are anonymous session references. Legacy event logs are omitted.

        == State ==
        \(DiagnosticPrivacy.redactAddresses(state))

        == Anonymous event log ==

        """
        for url in [EventLog.rotatedURL, EventLog.url] {
            if let text = try? String(contentsOf: url, encoding: .utf8) { out += DiagnosticPrivacy.redactAddresses(text) }
        }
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
