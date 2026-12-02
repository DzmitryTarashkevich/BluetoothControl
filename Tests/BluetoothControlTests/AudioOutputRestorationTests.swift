import Combine
import Testing
@testable import BluetoothControl

@MainActor
struct AudioOutputRestorationTests {
    private let original = AudioOutput(uid: "headphones", bluetoothAddress: nil)
    private let blocked = AudioOutput(uid: "speaker", bluetoothAddress: "84-d3-52-8b-dc-cb")
    private let fallback = AudioOutput(uid: "display", bluetoothAddress: nil)
    private let clock = TestClock()
    private let routing = FakeAudioRouting()
    private let restoration: AudioOutputRestoration

    init() {
        restoration = AudioOutputRestoration(routing: routing, clock: clock)
        routing.select(original)
        routing.available = [original, blocked, fallback]
        restoration.setEnabled(true)
    }

    @Test func restoresAfterMacOSFallsBackBeforeBlockConfirmation() {
        routing.select(blocked)
        routing.select(fallback)
        confirmBlock()
        clock.advance(by: 0.5)
        #expect(routing.output == original)
        #expect(routing.restorations == [original.uid])
    }

    @Test func fallbackCanBeAnotherBluetoothOutput() {
        routing.select(blocked)
        routing.select(AudioOutput(uid: "another-headset", bluetoothAddress: "11-22-33-44-55-66"))
        confirmBlock()
        clock.advance(by: 0.5)
        #expect(routing.restorations == [original.uid])
    }

    @Test func acceptsFallbackThatArrivesAfterBlockConfirmation() {
        routing.select(blocked)
        confirmBlock()
        clock.advance(by: 0.5)
        #expect(routing.restorations.isEmpty)
        routing.select(nil)
        routing.select(fallback)
        #expect(routing.restorations == [original.uid])
    }

    @Test func leavesSystemRecoveryAndLaterUserSelectionAlone() {
        routing.select(blocked)
        confirmBlock()
        routing.select(original)
        routing.select(fallback)
        clock.advance(by: 0.5)
        #expect(routing.restorations.isEmpty)
        #expect(routing.output == fallback)
    }

    @Test func ignoresAnUnrelatedBlockAndAnEarlierOutputChange() {
        routing.select(blocked)
        routing.select(fallback)
        restoration.confirmedBlock(address: "11-22-33-44-55-66")
        clock.advance(by: 3)
        confirmBlock()
        clock.advance(by: 0.5)
        #expect(routing.restorations.isEmpty)
    }

    @Test func dropsAStaleSelectionEvenWhenFallbackIsRecent() {
        routing.select(blocked)
        clock.advance(by: 60)
        routing.select(fallback)
        confirmBlock()
        clock.advance(by: 0.5)
        #expect(routing.restorations.isEmpty)
    }

    @Test func overlappingConfirmedBlocksRestoreTheOutputBeforeBoth() {
        let second = AudioOutput(uid: "second", bluetoothAddress: "11-22-33-44-55-66")
        routing.select(blocked)
        routing.select(second)
        routing.select(fallback)
        restoration.confirmedBlock(address: "11-22-33-44-55-66")
        confirmBlock()
        clock.advance(by: 0.5)
        #expect(routing.restorations == [original.uid])
    }

    @Test func confirmedTakeoverCanOutlastTheDisconnectBudgetWait() {
        routing.select(blocked)
        clock.advance(by: 30)
        routing.select(fallback)
        confirmBlock()
        clock.advance(by: 0.5)
        #expect(routing.restorations == [original.uid])
    }

    @Test func declinesAnUnavailableOriginalWithoutRetryingTheSameTakeover() {
        routing.select(blocked)
        routing.select(fallback)
        routing.available.removeAll { $0 == original }
        confirmBlock()
        clock.advance(by: 0.5)
        #expect(routing.output == fallback)
        routing.available.append(original)
        confirmBlock()
        clock.advance(by: 0.5)
        #expect(routing.restorations == [original.uid])
        #expect(routing.output == fallback)
    }

    @Test func turningTheOptionOffCancelsRecoveryAndObservation() {
        routing.select(blocked)
        confirmBlock()
        restoration.setEnabled(false)
        let reads = routing.reads
        routing.select(fallback)
        clock.advance(by: 0.5)
        #expect(routing.reads == reads)
        #expect(routing.restorations.isEmpty)
    }

    @Test func audioUIDRequiresBluetoothTransportAndRecognizableAddress() {
        #expect(AudioOutput.bluetoothAddress(for: "84-D3-52-8B-DC-CB:output", isBluetooth: true) == blocked.bluetoothAddress)
        #expect(AudioOutput.bluetoothAddress(for: "84:D3:52:8B:DC:CB", isBluetooth: true) == blocked.bluetoothAddress)
        #expect(AudioOutput.bluetoothAddress(for: "84-D3-52-8B-DC-CB:output", isBluetooth: false) == nil)
        #expect(AudioOutput.bluetoothAddress(for: "84-D3-52-8B-DC-CB:input", isBluetooth: true) == nil)
        #expect(AudioOutput.bluetoothAddress(for: "Bluetooth-84-D3-52-8B-DC-CB", isBluetooth: true) == nil)
    }

    private func confirmBlock() {
        restoration.confirmedBlock(address: "84-d3-52-8b-dc-cb")
    }
}

@MainActor
private final class FakeAudioRouting: AudioOutputRouting {
    private let changes = PassthroughSubject<Void, Never>()
    private var selected: AudioOutput?
    private(set) var reads = 0
    var available: [AudioOutput] = []
    var restorations: [String] = []

    var output: AudioOutput? {
        reads += 1
        return selected
    }

    func select(_ output: AudioOutput?) {
        selected = output
        changes.send()
    }

    func observeOutputChanges(_ changed: @escaping @MainActor () -> Void) -> AnyCancellable? {
        changes.sink { changed() }
    }

    func restoreOutput(_ uid: String, replacing currentUID: String) -> Bool {
        restorations.append(uid)
        guard output?.uid == currentUID, let previous = available.first(where: { $0.uid == uid }) else { return false }
        select(previous)
        return true
    }
}
