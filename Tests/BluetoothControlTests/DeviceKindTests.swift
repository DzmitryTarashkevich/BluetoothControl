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
        #expect(DeviceKind.from(major: 0x05, minor: 0x01) == .gamepad)
        #expect(DeviceKind.from(major: 0x05, minor: 0x02) == .gamepad)
        #expect(DeviceKind.from(major: 0x05, minor: 0x00) == .unknown)
    }

    @Test func magicTrackpadUsesItsOwnIconAfterRenaming() {
        let classic = DeviceKind.from(major: 0x05, minor: 0x25)
        let hid = DeviceKind.fromHID(usagePage: 0x0D, usage: 0x05)
        #expect(hid == .trackpad)
        let device = BTDevice(address: "aa-bb-cc-dd-ee-01", name: "Desk", isConnected: true,
                              isBlocked: false, isBusy: false,
                              kind: classic.refined(withHID: hid, advertisedName: nil))
        #expect(device.kind == .trackpad)
        #expect(device.symbolName == "rectangle.and.hand.point.up.left")
        #expect(classic.refined(withHID: .unknown, advertisedName: "Олег’s Magic Trackpad") == .trackpad)
        #expect(classic.refined(withHID: .mouse, advertisedName: "Magic Trackpad") == .trackpad)
    }

    @Test func advertisedTrackpadNameRefinesGenericPointingMetadata() {
        let name = "Acme MX Touch Pad"
        #expect(DeviceKind.mouse.refined(withHID: .unknown, advertisedName: name) == .trackpad)
        #expect(DeviceKind.unknown.refined(withHID: .mouse, advertisedName: name) == .trackpad)
        #expect(DeviceKind.digitizer.refined(withHID: .mouse, advertisedName: name) == .trackpad)
        #expect(DeviceKind.mouse.refined(withHID: .mouse, advertisedName: "Acme Mouse with Touchpad") == .mouse)
    }

    @Test func advertisedPrimaryRoleCanRefineAmbiguousPointingMetadata() {
        #expect(DeviceKind.mouse.refined(withHID: .mouse, advertisedName: "Wireless Gamepad with Touchpad") == .gamepad)
        #expect(DeviceKind.digitizer.refined(withHID: .unknown, advertisedName: "Keyboard with Touchpad") == .keyboard)
        #expect(DeviceKind.mouse.refined(withHID: .trackpad, advertisedName: "Wireless Gamepad") == .trackpad)
    }

    @Test func explicitDeviceTypesTakePriorityOverATouchpadName() {
        let name = "Acme Touchpad"
        #expect(DeviceKind.keyboard.refined(withHID: .trackpad, advertisedName: name) == .keyboard)
        #expect(DeviceKind.gamepad.refined(withHID: .trackpad, advertisedName: name) == .gamepad)
        #expect(DeviceKind.digitizer.refined(withHID: .penDigitizer, advertisedName: name) == .penDigitizer)
        #expect(DeviceKind.mouse.refined(withHID: .gamepad, advertisedName: name) == .gamepad)
        #expect(DeviceKind.mouse.refined(withHID: .keyboard, advertisedName: name) == .keyboard)
        #expect(DeviceKind.digitizer.refined(withHID: .keyboard, advertisedName: name) == .keyboard)
    }

    @Test func graphicsTabletUsesPenIconOnlyWithPenUsage() {
        let classic = DeviceKind.from(major: 0x05, minor: 0x25)
        #expect(classic == .digitizer)
        #expect(DeviceKind.from(major: 0x05, minor: 0x05) == .digitizer)
        let genericDigitizer = DeviceKind.fromHID(usagePage: 0x0D, usage: 0x01)
        #expect(classic.refined(withHID: genericDigitizer, advertisedName: "Drawing Tablet").symbolName == "cursorarrow")

        let pen = DeviceKind.fromHID(usagePage: 0x0D, usage: 0x02)
        let lightPen = DeviceKind.fromHID(usagePage: 0x0D, usage: 0x03)
        let touchpad = DeviceKind.fromHID(usagePage: 0x0D, usage: 0x05)
        #expect(pen == .penDigitizer)
        #expect(lightPen == .penDigitizer)
        #expect(classic.refined(withHID: pen, advertisedName: nil).symbolName == "pencil.tip")
        #expect(DeviceKind.preferredHIDKind(touchpad, pen) == .penDigitizer)
        #expect(DeviceKind.preferredHIDKind(pen, touchpad) == .penDigitizer)
    }

    @Test func explicitBluetoothDigitalPenUsesPenIconWithoutHID() {
        for minor in [0x07, 0x27] {
            let classic = DeviceKind.from(major: 0x05, minor: minor)
            #expect(classic.refined(withHID: .unknown, advertisedName: nil).symbolName == "pencil.tip")
        }
    }

    @Test func gamepadWithTouchpadKeepsItsControllerIcon() {
        let gamepad = DeviceKind.fromHID(usagePage: 0x01, usage: 0x05)
        let touchpad = DeviceKind.fromHID(usagePage: 0x0D, usage: 0x05)
        let combinedHID = DeviceKind.preferredHIDKind(gamepad, touchpad)
        #expect(combinedHID == .gamepad)
        #expect(DeviceKind.preferredHIDKind(touchpad, gamepad) == .gamepad)
        let withoutClassicClass = DeviceKind.unknown.refined(withHID: combinedHID, advertisedName: nil)
        #expect(withoutClassicClass.symbolName == "gamecontroller")

        for minor in [0x02, 0x22] {
            let classic = DeviceKind.from(major: 0x05, minor: minor)
            let kind = classic.refined(withHID: touchpad, advertisedName: "Controller with Touchpad")
            #expect(kind.symbolName == "gamecontroller")
        }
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
        #expect(DeviceKind.guessFromName("Magic Trackpad") == .trackpad)
        #expect(DeviceKind.guessFromName("Wireless Gamepad with Touchpad") == .gamepad)
        #expect(DeviceKind.guessFromName("Gadget") == .unknown)
    }
}
