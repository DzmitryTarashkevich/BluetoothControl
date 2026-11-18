import Testing
@testable import BluetoothControl

struct DeviceKindTests {
    @Test func hidPrimaryUsageIdentifiesMouseKeyboardAndGamepad() {
        #expect(DeviceKind.fromHID(usagePage: 1, usage: 2) == .mouse)
        #expect(DeviceKind.fromHID(usagePage: 1, usage: 6) == .keyboard)
        #expect(DeviceKind.fromHID(usagePage: 1, usage: 5) == .gamepad)
        #expect(DeviceKind.fromHID(usagePage: 12, usage: 2) == .unknown)
        #expect(DeviceKind.fromHID(usagePage: 1, usage: 1) == .unknown)
    }
    @Test func audioVideoMinorClasses() {
        #expect(DeviceKind.from(major: 0x04, minor: 0x01) == .headphones)
        #expect(DeviceKind.from(major: 0x04, minor: 0x02) == .headphones)
        #expect(DeviceKind.from(major: 0x04, minor: 0x06) == .headphones)
        #expect(DeviceKind.from(major: 0x04, minor: 0x05) == .speaker)
        #expect(DeviceKind.from(major: 0x04, minor: 0x0A) == .headphones)
    }

    @Test func peripheralMinorClasses() {
        #expect(DeviceKind.from(major: 0x05, minor: 0x10) == .keyboard)
        #expect(DeviceKind.from(major: 0x05, minor: 0x30) == .keyboard)
        #expect(DeviceKind.from(major: 0x05, minor: 0x20) == .mouse)
        #expect(DeviceKind.from(major: 0x05, minor: 0x25) == .gamepad)
        #expect(DeviceKind.from(major: 0x05, minor: 0x00) == .unknown)
    }

    @Test func otherMajorClasses() {
        #expect(DeviceKind.from(major: 0x01, minor: 0) == .computer)
        #expect(DeviceKind.from(major: 0x02, minor: 0) == .phone)
        #expect(DeviceKind.from(major: 0x09, minor: 0) == .watch)
        #expect(DeviceKind.from(major: 0x06, minor: 0x80) == .printer)
        #expect(DeviceKind.from(major: 0x06, minor: 0x10) == .display)
        #expect(DeviceKind.from(major: 0x00, minor: 0) == .unknown)
    }

    @Test func preferredNameUsesTheSystemSettingsRename() {
        #expect(preferredDeviceName(
            advertised: "soundcore Space 2", display: "Space 2", address: "84-9d-4b-ec-cf-5e") == "Space 2")
    }

    @Test func preferredNameIgnoresAnAddressShownAsDisplayName() {
        #expect(preferredDeviceName(
            advertised: "UGREEN BLE Mouse", display: "C6:54:43:9F:D1:68", address: "c6-54-43-9f-d1-68")
            == "UGREEN BLE Mouse")
    }

    @Test func preferredNameFallsBackWhenDisplayNameIsMissing() {
        #expect(preferredDeviceName(
            advertised: "WH-1000XM4", display: nil, address: "88-c9-e8-fa-73-91") == "WH-1000XM4")
        #expect(preferredDeviceName(
            advertised: "WH-1000XM4", display: "  ", address: "88-c9-e8-fa-73-91") == "WH-1000XM4")
    }

    @Test func batteryProbeParsesReportedParts() {
        let parsed = parseBatteryProbe("84-9d-4b-ec-cf-5e 70 - - -\nC6:54:43:9F:D1:68 - - - -\n")
        #expect(parsed["84-9d-4b-ec-cf-5e"]?.single == 70)
        #expect(parsed["c6-54-43-9f-d1-68"] == nil)
    }

    @Test func nameFallback() {
        #expect(DeviceKind.guessFromName("Anker PowerConf S3") == .speaker)
        #expect(DeviceKind.guessFromName("AirPods Pro") == .headphones)
        #expect(DeviceKind.guessFromName("UGREEN BLE Mouse") == .mouse)
        #expect(DeviceKind.guessFromName("Gadget") == .unknown)
    }
}
