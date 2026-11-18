import Foundation
import Testing
@testable import BluetoothControl

struct DiagnosticPrivacyTests {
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
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent(".build/privacy-tests/\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("events.log")
        let writer = EventLogWriter(url: file, privateDirectory: true)
        writer.append("Connected aa-bb-cc-dd-ee-ff")
        writer.flush()
        let text = try String(contentsOf: file, encoding: .utf8)
        #expect(!text.contains("aa-bb-cc-dd-ee-ff"))
        #expect(text.contains(diagnosticDeviceID("aa-bb-cc-dd-ee-ff")))
        let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
        let directoryMode = try FileManager.default.attributesOfItem(atPath: root.path)[.posixPermissions] as? Int
        #expect(directoryMode == 0o700)
    }
}
