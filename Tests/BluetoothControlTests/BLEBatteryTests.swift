import Foundation
import Testing
@testable import BluetoothControl

struct BLEBatteryTests {
    @Test func cancelledConnectionMustSettleBeforeRetry() {
        var gate = BLEConnectionGate()
        let first = UUID()
        let other = UUID()
        gate.retire(first)
        #expect(!gate.canStart(first))
        #expect(gate.canStart(other))
        gate.settled(other)
        #expect(!gate.canStart(first))
        gate.settled(first)
        #expect(gate.canStart(first))
    }
    @Test func lastBatterySurvivesRefreshUntilActualDisconnect() {
        var state = BLEBatteryState()
        let uuid = UUID()
        let address = "aa-bb-cc-dd-ee-ff"
        let first = state.begin(address: address, identifier: uuid)
        let initialAccepted = state.accept(Data([90]), identifier: uuid, generation: first)
        #expect(initialAccepted)
        state.abandon(address: address)
        #expect(state.level(address: address, identifier: uuid) == 90)
        let abandoned = state.accept(Data([30]), identifier: uuid, generation: first)
        #expect(!abandoned)
        let retry = state.begin(address: address, identifier: uuid)
        #expect(state.level(address: address, identifier: uuid) == 90)
        let oldAccepted = state.accept(Data([20]), identifier: uuid, generation: first)
        #expect(!oldAccepted)
        let refreshed = state.accept(Data([80]), identifier: uuid, generation: retry)
        #expect(refreshed)
        #expect(state.level(address: address, identifier: uuid) == 80)
        state.disconnect(address: address)
        #expect(state.level(address: address, identifier: uuid) == nil)
    }

    @Test func cachedBatteryExpiresAfterTenMinutes() {
        var state = BLEBatteryState()
        let uuid = UUID()
        let address = "aa-bb-cc-dd-ee-ff"
        let now = Date(timeIntervalSince1970: 1000)
        let generation = state.begin(address: address, identifier: uuid)
        let accepted = state.accept(Data([90]), identifier: uuid, generation: generation, at: now)
        #expect(accepted)
        #expect(state.level(address: address, identifier: uuid, at: now.addingTimeInterval(599)) == 90)
        #expect(state.level(address: address, identifier: uuid, at: now.addingTimeInterval(601)) == nil)
    }
    @Test func batteryLevelRequiresOneValidByte() {
        #expect(parseBLEBatteryLevel(Data([0x4b])) == 75)
        #expect(parseBLEBatteryLevel(Data([0])) == 0)
        #expect(parseBLEBatteryLevel(Data([100])) == 100)
        #expect(parseBLEBatteryLevel(Data()) == nil)
        #expect(parseBLEBatteryLevel(Data([101])) == nil)
        #expect(parseBLEBatteryLevel(Data([75, 0])) == nil)
    }

    @Test func identityAndDisconnectRejectStaleResults() {
        var state = BLEBatteryState()
        let uuid = UUID(uuidString: "21E5F211-4730-0C4B-2F5C-2A3B9B221831")!
        let other = UUID()
        let first = state.begin(address: "C6:54:43:9F:D1:68", identifier: uuid)
        let wrongID = state.accept(Data([75]), identifier: other, generation: first)
        #expect(!wrongID)
        let accepted = state.accept(Data([75]), identifier: uuid, generation: first)
        #expect(accepted)
        #expect(state.level(address: "c6-54-43-9f-d1-68", identifier: uuid) == 75)
        #expect(state.level(address: "c6-54-43-9f-d1-69", identifier: uuid) == nil)
        #expect(state.level(address: "c6-54-43-9f-d1-68", identifier: other) == nil)
        state.disconnect(address: "c6-54-43-9f-d1-68")
        #expect(state.level(address: "c6-54-43-9f-d1-68", identifier: uuid) == nil)
        let second = state.begin(address: "c6-54-43-9f-d1-68", identifier: uuid)
        let stale = state.accept(Data([75]), identifier: uuid, generation: first)
        #expect(!stale)
        let current = state.accept(Data([100]), identifier: uuid, generation: second)
        #expect(current)
    }
}
