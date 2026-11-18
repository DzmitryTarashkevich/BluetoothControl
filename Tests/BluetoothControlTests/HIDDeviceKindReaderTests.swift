import Foundation
import Testing
@testable import BluetoothControl

@MainActor
struct HIDDeviceKindReaderTests {
    private func defaults() -> UserDefaults {
        UserDefaults(suiteName: "HIDDeviceKindReaderTests.\(UUID().uuidString)")!
    }

    @Test func remembersKindAfterDisappearanceAndRestart() {
        let store = defaults()
        var snapshot: [String: DeviceKind] = ["AA:BB:CC:DD:EE:01": .keyboard]
        let reader = HIDDeviceKindReader(defaults: store, refreshInterval: 0, snapshot: { snapshot })
        #expect(reader.kind(for: "aa-bb-cc-dd-ee-01") == .keyboard)
        snapshot = [:]
        #expect(reader.kind(for: "AA:BB:CC:DD:EE:01") == .keyboard)
        let restarted = HIDDeviceKindReader(defaults: store, refreshInterval: 0, snapshot: { [:] })
        #expect(restarted.kind(for: "aa-bb-cc-dd-ee-01") == .keyboard)
    }

    @Test func reattachUpdatesKindWithoutAffectingOtherDevices() {
        let store = defaults()
        var snapshot: [String: DeviceKind] = ["aa-bb-cc-dd-ee-01": .keyboard, "aa-bb-cc-dd-ee-02": .mouse]
        let reader = HIDDeviceKindReader(defaults: store, refreshInterval: 0, snapshot: { snapshot })
        #expect(reader.kind(for: "aa-bb-cc-dd-ee-01") == .keyboard)
        snapshot = ["AA:BB:CC:DD:EE:01": .gamepad]
        #expect(reader.kind(for: "aa-bb-cc-dd-ee-01") == .gamepad)
        #expect(reader.kind(for: "aa-bb-cc-dd-ee-02") == .mouse)
        let restarted = HIDDeviceKindReader(defaults: store, refreshInterval: 0, snapshot: { [:] })
        #expect(restarted.kind(for: "aa-bb-cc-dd-ee-01") == .gamepad)
        #expect(restarted.kind(for: "aa-bb-cc-dd-ee-02") == .mouse)
    }

    @Test func unknownAndInvalidSnapshotsDoNotReplaceKnownKinds() {
        let store = defaults()
        var snapshot: [String: DeviceKind] = ["aa-bb-cc-dd-ee-01": .keyboard]
        let reader = HIDDeviceKindReader(defaults: store, refreshInterval: 0, snapshot: { snapshot })
        #expect(reader.kind(for: "aa-bb-cc-dd-ee-01") == .keyboard)
        snapshot = ["aa-bb-cc-dd-ee-01": .unknown, "invalid": .mouse, "aa-bb-cc-dd-ee-02": .headphones]
        #expect(reader.kind(for: "aa-bb-cc-dd-ee-01") == .keyboard)
        #expect(reader.kind(for: "invalid") == .unknown)
        #expect(reader.kind(for: "aa-bb-cc-dd-ee-02") == .unknown)
        let restarted = HIDDeviceKindReader(defaults: store, refreshInterval: 0, snapshot: { [:] })
        #expect(restarted.kind(for: "aa-bb-cc-dd-ee-01") == .keyboard)
    }

    @Test func malformedStoredValuesAreIgnoredWithoutLosingValidEntries() {
        let store = defaults()
        store.set(["AA:BB:CC:DD:EE:01": "keyboard", "aa-bb-cc-dd-ee-02": "unknown", "aa-bb-cc-dd-ee-03": "nonsense", "invalid": "mouse", "aa-bb-cc-dd-ee-04": 12], forKey: "hidDeviceKinds")
        let reader = HIDDeviceKindReader(defaults: store, refreshInterval: 0, snapshot: { [:] })
        #expect(reader.kind(for: "aa-bb-cc-dd-ee-01") == .keyboard)
        #expect(reader.kind(for: "aa-bb-cc-dd-ee-02") == .unknown)
        #expect(reader.kind(for: "aa-bb-cc-dd-ee-03") == .unknown)
        #expect(reader.kind(for: "invalid") == .unknown)
        #expect(reader.kind(for: "aa-bb-cc-dd-ee-04") == .unknown)
    }

}
