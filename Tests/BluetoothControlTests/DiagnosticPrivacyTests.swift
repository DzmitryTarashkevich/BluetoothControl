import Darwin
import Foundation
import Testing
@testable import BluetoothControl

struct DiagnosticPrivacyTests {
    private func fixtureDirectory() -> URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent(".build/privacy-tests/\(UUID())")
    }

    @Test func deviceTokensNormalizeWithoutRetainingAddresses() {
        let token = diagnosticDeviceID("AA:BB:CC:DD:EE:FF")
        #expect(token == diagnosticDeviceID("aa-bb-cc-dd-ee-ff"))
        #expect(token != diagnosticDeviceID("aa-bb-cc-dd-ee-00"))
        #expect(!token.contains("aa-bb"))
        let text = DiagnosticPrivacy.redactAddresses("device [AA:BB:CC:DD:EE:FF] paired aa-bb-cc-dd-ee-ff")
        #expect(!text.contains("AA:BB"))
        #expect(!text.contains("aa-bb"))
        #expect(text.contains(token))
    }

    @Test func logsUseOwnerOnlyPermissionsAndAnonymousAddresses() throws {
        let root = fixtureDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("events.log")
        let writer = EventLogWriter(url: file, privateDirectory: true)
        writer.append("Connected aa-bb-cc-dd-ee-ff")
        let text = writer.snapshot()
        #expect(!text.contains("aa-bb-cc-dd-ee-ff"))
        #expect(text.contains(diagnosticDeviceID("aa-bb-cc-dd-ee-ff")))
        let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
        let directoryMode = try FileManager.default.attributesOfItem(atPath: root.path)[.posixPermissions] as? Int
        #expect(directoryMode == 0o700)
    }

    @Test func eventSnapshotIncludesPendingWritesAndSkipsSymbolicLinks() throws {
        let root = fixtureDirectory()
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let log = root.appendingPathComponent("events-v2.log")
        let rotated = root.appendingPathComponent("events-v2.1.log")
        let unrelated = root.appendingPathComponent("unrelated.txt")
        try "unrelated private content".write(to: unrelated, atomically: true, encoding: .utf8)
        try fm.createSymbolicLink(at: rotated, withDestinationURL: unrelated)
        let writer = EventLogWriter(url: log, privateDirectory: true)
        writer.append("Current event")
        let snapshot = writer.snapshot()
        #expect(!snapshot.contains("unrelated private content"))
        #expect(snapshot.contains("Current event"))
    }

    @Test func reportReplacesAnExistingFileWithOwnerOnlyPermissions() throws {
        let root = fixtureDirectory()
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let file = root.appendingPathComponent("report.txt")
        try "old report".write(to: file, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)

        try Diagnostics.writeReport("new report", to: file)

        #expect(try String(contentsOf: file, encoding: .utf8) == "new report")
        let mode = try fm.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
        #expect(try fm.contentsOfDirectory(atPath: root.path) == ["report.txt"])
    }

    @Test func eventSnapshotIncludesBothFilesAfterRotation() throws {
        let root = fixtureDirectory()
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let log = root.appendingPathComponent("events-v2.log")
        let filler = String(repeating: " ", count: 2 * 1024 * 1024)
        try "Previous event\n\(filler)\n".write(to: log, atomically: true, encoding: .utf8)

        let writer = EventLogWriter(url: log, privateDirectory: true)
        writer.append("Current event")
        let snapshot = writer.snapshot()

        #expect(snapshot.hasPrefix("Previous event\n"))
        #expect(snapshot.hasSuffix("Current event\n"))
        #expect(snapshot.components(separatedBy: "Previous event").count == 2)
        #expect(snapshot.components(separatedBy: "Current event").count == 2)
    }

    @Test func failedReportReplacementKeepsTheDestinationAndRemovesStaging() throws {
        let root = fixtureDirectory()
        let fm = FileManager.default
        let destination = root.appendingPathComponent("report.txt", isDirectory: true)
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let marker = destination.appendingPathComponent("marker")
        try "keep this".write(to: marker, atomically: true, encoding: .utf8)

        #expect(throws: POSIXError.self) { try Diagnostics.writeReport("new report", to: destination) }

        #expect(try String(contentsOf: marker, encoding: .utf8) == "keep this")
        #expect(try fm.contentsOfDirectory(atPath: root.path) == ["report.txt"])
    }

    @Test func eventSnapshotSkipsPipesWithoutBlockingTheWriter() throws {
        let root = fixtureDirectory()
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let log = root.appendingPathComponent("events-v2.log")
        let rotated = root.appendingPathComponent("events-v2.1.log")
        try "previous event\n".write(to: rotated, atomically: true, encoding: .utf8)
        try #require(mkfifo(log.path, 0o600) == 0)

        let writer = EventLogWriter(url: log, privateDirectory: true)
        writer.append("unwritable event")
        #expect(writer.snapshot() == "previous event\n")
    }
}
