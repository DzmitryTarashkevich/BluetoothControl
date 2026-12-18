import Foundation
import Testing
@testable import BluetoothControl

@MainActor
struct ConnectEventCoordinatorTests {
    let addr = "84-d3-52-8b-dc-cb"
    let controller = FakeController()
    let notifier = FakeNotifier()
    let clock = TestClock()
    let blocklist: Blocklist
    let coordinator: ConnectEventCoordinator
    let settings: Settings

    init() {
        let defaults = makeDefaults()
        blocklist = Blocklist(defaults: defaults)
        settings = Settings(defaults: defaults)
        coordinator = ConnectEventCoordinator(
            controller: controller, blocklist: blocklist, settings: settings,
            notifier: notifier, usage: UsageTracker(defaults: defaults), clock: clock)
        controller.add(addr, name: "Anker PowerConf S3")
        blocklist.setBlocked(true, address: addr)
    }

    @Test func batteryEligibilityUsesGlobalPolicyAndPermittedSessions() {
        #expect(!coordinator.permitsBatteryRead(address: addr))
        blocklist.setBlocked(false, address: addr)
        #expect(coordinator.permitsBatteryRead(address: addr))
        settings.manualOnlyForAll = true
        #expect(!coordinator.permitsBatteryRead(address: addr))
        coordinator.permitCurrentSession(address: addr, reason: "manual")
        #expect(coordinator.permitsBatteryRead(address: addr))
        coordinator.deviceDisconnected(address: addr)
        #expect(!coordinator.permitsBatteryRead(address: addr))
        coordinator.noteManualConnect(address: addr)
        #expect(coordinator.permitsBatteryRead(address: addr))
        clock.advance(by: 61)
        #expect(!coordinator.permitsBatteryRead(address: addr))
    }

    @Test func globalModeBlocksAutomaticReconnectAfterManualSession() async {
        blocklist.setBlocked(false, address: addr)
        settings.manualOnlyForAll = true
        await autoConnect()
        #expect(controller.forceDisconnectCalls == [addr])
        coordinator.noteManualConnect(address: addr)
        clock.advance(by: 3)
        await autoConnect()
        #expect(controller.isConnected(addr))
        #expect(!blocklist.isBlocked(addr))

        coordinator.deviceDisconnected(address: addr)
        controller.setConnected(addr, false)
        clock.advance(by: 3)
        await autoConnect()
        #expect(controller.forceDisconnectCalls == [addr, addr])
        #expect(!controller.isConnected(addr))
    }

    @Test func pairingKeepsOnlyTheSelectedNewDevicesFirstConnection() async {
        let selected = "01-02-03-04-05-06"
        let unrelated = "11-12-13-14-15-16"
        settings.manualOnlyForAll = true
        coordinator.beginPairing()
        await autoConnect()
        #expect(controller.forceDisconnectCalls == [addr])

        controller.add(selected, name: "Selected", connected: true)
        controller.add(unrelated, name: "Unrelated", connected: true)
        coordinator.connectEventReceived(address: selected, name: "Selected")
        coordinator.sweepBlockedConnected(reason: "periodic")
        await coordinator.waitForPendingDisconnects()
        #expect(controller.forceDisconnectCalls == [addr])
        #expect(!coordinator.isPermitted(selected))

        coordinator.finishPairing(pairedAddress: selected)
        await coordinator.waitForPendingDisconnects()
        #expect(controller.isConnected(selected))
        #expect(coordinator.isPermitted(selected))
        #expect(controller.forceDisconnectCalls == [addr, unrelated])

        coordinator.deviceDisconnected(address: selected)
        coordinator.connectEventReceived(address: selected, name: "Selected")
        await coordinator.waitForPendingDisconnects()
        #expect(controller.forceDisconnectCalls == [addr, unrelated, selected])
    }

    @Test func successfulPairingWithoutAResultAllowsTheOnlyNewPair() async {
        let selected = "01-02-03-04-05-06"
        settings.manualOnlyForAll = true
        coordinator.beginPairing()
        controller.add(selected, name: "Selected")

        // macOS returned success without a device. Its connection can arrive after the window closes.
        coordinator.finishPairing(pairedAddress: nil, systemReportedSuccess: true)
        controller.setConnected(selected, true)
        coordinator.connectEventReceived(address: selected, name: "Selected")
        await coordinator.waitForPendingDisconnects()
        #expect(coordinator.isPermitted(selected))
        #expect(controller.forceDisconnectCalls.isEmpty)

        coordinator.deviceDisconnected(address: selected)
        coordinator.connectEventReceived(address: selected, name: "Selected")
        await coordinator.waitForPendingDisconnects()
        #expect(controller.forceDisconnectCalls == [selected])
    }

    @Test func pairingResultForASavedDevicePreservesItsBlock() async {
        coordinator.beginPairing()
        coordinator.finishPairing(pairedAddress: addr, systemReportedSuccess: true)
        await autoConnect()
        #expect(controller.forceDisconnectCalls == [addr])
    }

    @Test func successfulPairingWithoutAResultDoesNotGuessBetweenNewPairs() async {
        let first = "01-02-03-04-05-06"
        let second = "11-12-13-14-15-16"
        settings.manualOnlyForAll = true
        coordinator.beginPairing()
        controller.add(first, connected: true)
        controller.add(second, connected: true)
        coordinator.connectEventReceived(address: first, name: "First")
        coordinator.connectEventReceived(address: second, name: "Second")

        coordinator.finishPairing(pairedAddress: nil, systemReportedSuccess: true)
        await coordinator.waitForPendingDisconnects()
        #expect(Set(controller.forceDisconnectCalls) == Set([first, second]))
    }

    @Test func cancellingPairingRestoresBlockingForDeferredConnectionEvents() async {
        let nearby = "01-02-03-04-05-06"
        settings.manualOnlyForAll = true
        coordinator.beginPairing()
        controller.add(nearby, name: "Nearby", connected: true)
        coordinator.connectEventReceived(address: nearby, name: "Nearby")
        await coordinator.waitForPendingDisconnects()
        #expect(controller.forceDisconnectCalls.isEmpty)

        coordinator.finishPairing(pairedAddress: nil)
        await coordinator.waitForPendingDisconnects()
        #expect(controller.forceDisconnectCalls == [nearby])
    }

    /// The device (re)connects and IOBluetooth reports it.
    func autoConnect() async {
        controller.setConnected(addr, true)
        coordinator.connectEventReceived(address: addr, name: "Anker PowerConf S3")
        await coordinator.waitForPendingDisconnects()
    }

    @Test func autoConnectOfBlockedDeviceIsDisconnected() async {
        await autoConnect()
        #expect(controller.forceDisconnectCalls == [addr])
        #expect(!controller.isConnected(addr))
        #expect(notifier.blocked == [addr])
    }

    @Test func earlyConnectCallbackStillOffersConnectOnceAfterTheLinkSettles() async {
        coordinator.connectEventReceived(address: addr, name: "Test headset")
        coordinator.connectEventReceived(address: addr, name: "Test headset")
        #expect(notifier.blocked.isEmpty)

        controller.setConnected(addr, true)
        clock.advance(by: coordinator.linkSettleDelay + 0.1)
        await coordinator.waitForPendingDisconnects()

        #expect(controller.forceDisconnectCalls == [addr])
        #expect(notifier.blocked == [addr])
    }

    @Test func notificationSettingIsCheckedWhenAnEarlyConnectionIsConfirmed() async {
        coordinator.connectEventReceived(address: addr, name: "Test headset")
        settings.notifyWhenBlocked = false
        controller.setConnected(addr, true)
        clock.advance(by: coordinator.linkSettleDelay + 0.1)
        await coordinator.waitForPendingDisconnects()

        #expect(controller.forceDisconnectCalls == [addr])
        #expect(notifier.blocked.isEmpty)
    }

    @Test func disablingGlobalBlockingCancelsAQueuedDisconnect() async {
        blocklist.setBlocked(false, address: addr)
        settings.manualOnlyForAll = true
        controller.setConnected(addr, true)
        coordinator.connectEventReceived(address: addr, name: "Test headset")

        settings.manualOnlyForAll = false
        await coordinator.waitForPendingDisconnects()

        #expect(controller.isConnected(addr))
        #expect(controller.forceDisconnectCalls.isEmpty)
        #expect(notifier.blocked.isEmpty)
    }

    @Test func manualIntentCancelsAQueuedDisconnect() async {
        controller.setConnected(addr, true)
        coordinator.connectEventReceived(address: addr, name: "Test headset")

        coordinator.noteManualConnect(address: addr)
        await coordinator.waitForPendingDisconnects()

        #expect(controller.isConnected(addr))
        #expect(controller.forceDisconnectCalls.isEmpty)
        #expect(notifier.blocked.isEmpty)
    }

    @Test func manualConnectWaitsForADisconnectAlreadySentToBluetooth() async {
        let (disconnectStarted, commandSent) = AsyncStream<Void>.makeStream()
        let (inFlightDisconnect, commandCompleted) = AsyncStream<Void>.makeStream()
        controller.afterDisconnectRequest = {
            commandSent.yield()
            commandSent.finish()
            for await _ in inFlightDisconnect { break }
        }
        controller.setConnected(addr, true)
        coordinator.connectEventReceived(address: addr, name: "Test headset")
        for await _ in disconnectStarted { break }

        let manual = Task {
            #expect(await coordinator.prepareManualConnection(address: addr))
            return controller.isConnected(addr)
        }
        for _ in 0..<100 where !coordinator.permitsBatteryRead(address: addr) {
            await Task.yield()
        }
        #expect(coordinator.permitsBatteryRead(address: addr))

        // A duplicate callback for the old link must leave the new manual allowance pending.
        coordinator.connectEventReceived(address: addr, name: "Test headset")
        #expect(!coordinator.isPermitted(addr))
        controller.setConnected(addr, false)
        coordinator.deviceDisconnected(address: addr)
        #expect(coordinator.permitsBatteryRead(address: addr))
        commandCompleted.yield()
        commandCompleted.finish()

        let connectedWhenPreparingFinished = await manual.value
        #expect(!connectedWhenPreparingFinished)
        #expect(coordinator.permitsBatteryRead(address: addr))
        #expect(controller.forceDisconnectCalls == [addr])
    }

    @Test func powerOffCancelsAQueuedDisconnectEvenIfTheDeviceStillReportsAConnection() async {
        controller.setConnected(addr, true)
        coordinator.connectEventReceived(address: addr, name: "Test headset")

        coordinator.bluetoothPoweredOff()
        await coordinator.waitForPendingDisconnects()

        #expect(controller.forceDisconnectCalls.isEmpty)
        #expect(notifier.blocked.isEmpty)
    }

    @Test func allowedDeviceIsLeftAloneAndWatched() async {
        blocklist.setBlocked(false, address: addr)
        await autoConnect()
        #expect(controller.forceDisconnectCalls.isEmpty)
        #expect(coordinator.isPermitted(addr))
        #expect(controller.observed.contains(addr))
    }

    @Test func manualGraceAllowsConnectAndProtectsSession() async {
        coordinator.noteManualConnect(address: addr)
        await autoConnect()
        #expect(controller.forceDisconnectCalls.isEmpty)
        #expect(coordinator.isPermitted(addr))

        clock.advance(by: 120)   // grace long gone
        coordinator.sweepBlockedConnected(reason: "periodic")
        await coordinator.waitForPendingDisconnects()
        #expect(controller.isConnected(addr))
    }

    @Test func manualGraceIsOneShot() async {
        coordinator.noteManualConnect(address: addr)
        await autoConnect()
        coordinator.deviceDisconnected(address: addr)
        controller.setConnected(addr, false)
        clock.advance(by: 5)
        await autoConnect()
        #expect(controller.forceDisconnectCalls == [addr])
    }

    @Test func sweepConfirmsManualSessionWhenTheConnectEventReportsDisconnected() async {
        coordinator.noteManualConnect(address: addr)
        coordinator.connectEventReceived(address: addr, name: "Test headset")
        controller.probedConnectionStates[addr] = true

        clock.advance(by: 30)
        coordinator.sweepBlockedConnected(reason: "periodic")
        await coordinator.waitForPendingDisconnects()
        #expect(coordinator.isPermitted(addr))

        clock.advance(by: 60)
        coordinator.sweepBlockedConnected(reason: "periodic")
        await coordinator.waitForPendingDisconnects()
        #expect(controller.isConnected(addr))
        #expect(controller.forceDisconnectCalls.isEmpty)

        coordinator.deviceDisconnected(address: addr)
        await autoConnect()
        #expect(controller.forceDisconnectCalls == [addr])
    }

    @Test func confirmedConnectionConsumesGraceWithoutAConnectEvent() async {
        coordinator.noteManualConnect(address: addr)
        controller.setConnected(addr, true)
        // The transport can confirm success even when its connect notification is missed.
        coordinator.permitCurrentSession(address: addr, reason: "wake exception")

        controller.setConnected(addr, false)
        coordinator.deviceDisconnected(address: addr)
        await autoConnect()

        #expect(controller.forceDisconnectCalls == [addr])
        #expect(!coordinator.isPermitted(addr))
    }

    @Test func debouncedReconnectIsRecheckedNotDropped() async {
        await autoConnect()
        clock.advance(by: 0.5)
        await autoConnect()      // inside the 2s debounce window
        #expect(controller.forceDisconnectCalls.count == 1)
        #expect(controller.isConnected(addr))
        #expect(coordinator.pendingRecheckCount == 1)

        clock.advance(by: 2)
        await coordinator.waitForPendingDisconnects()
        #expect(controller.forceDisconnectCalls.count == 2)
        #expect(!controller.isConnected(addr))
    }

    @Test func eleventhAttemptWaitsUntilOldestAttemptLeavesRollingWindow() async {
        for attempt in 1...10 {
            await autoConnect()
            #expect(controller.forceDisconnectCalls.count == attempt)
            coordinator.deviceDisconnected(address: addr)
            clock.advance(by: 1)
        }
        #expect(notifier.storms.isEmpty)

        await autoConnect()
        #expect(controller.forceDisconnectCalls.count == 10)
        #expect(controller.isConnected(addr))
        #expect(notifier.storms.count == 1)

        let other = "11-22-33-44-55-66"
        controller.add(other, connected: true)
        blocklist.setBlocked(true, address: other)
        coordinator.sweepBlockedConnected(reason: "periodic")
        await coordinator.waitForPendingDisconnects()
        #expect(controller.forceDisconnectCalls.last == other)
        #expect(controller.forceDisconnectCalls.filter { $0 == addr }.count == 10)

        clock.advance(by: 19.9)
        await autoConnect()
        await autoConnect() // Duplicate callback cannot supersede the budget recheck.
        #expect(controller.isConnected(addr))
        clock.advance(by: 0.2)
        await coordinator.waitForPendingDisconnects()
        #expect(!controller.isConnected(addr))
        #expect(controller.forceDisconnectCalls.filter { $0 == addr }.count == 11)

        coordinator.deviceDisconnected(address: addr)
        await autoConnect()
        #expect(controller.isConnected(addr))
        #expect(controller.forceDisconnectCalls.filter { $0 == addr }.count == 11)
        clock.advance(by: 1)
        await coordinator.waitForPendingDisconnects()
        #expect(controller.forceDisconnectCalls.filter { $0 == addr }.count == 12)
        #expect(notifier.storms.count == 1)
    }

    @Test func failedDisconnectsUseTheSameRollingBudget() async {
        controller.setConnected(addr, true)
        controller.disconnectSucceeds = false
        for _ in 0..<11 {
            coordinator.sweepBlockedConnected(reason: "periodic")
            await coordinator.waitForPendingDisconnects()
        }
        #expect(controller.forceDisconnectCalls.count == 10)
        #expect(notifier.storms.count == 1)

        controller.disconnectSucceeds = true
        clock.advance(by: 30.1)
        await coordinator.waitForPendingDisconnects()
        #expect(controller.forceDisconnectCalls.count == 11)
        #expect(!controller.isConnected(addr))
    }

    @Test func launchImmunityLastsUntilFirstDisconnect() async {
        controller.setConnected(addr, true)
        coordinator.permitCurrentSession(address: addr, reason: "connected at launch")
        coordinator.connectEventReceived(address: addr, name: "Anker PowerConf S3")
        coordinator.sweepBlockedConnected(reason: "periodic")
        await coordinator.waitForPendingDisconnects()
        #expect(controller.forceDisconnectCalls.isEmpty)

        controller.setConnected(addr, false)
        coordinator.deviceDisconnected(address: addr)
        clock.advance(by: 5)
        await autoConnect()
        #expect(controller.forceDisconnectCalls == [addr])
    }

    @Test func powerOnSweepBlocksReconnectAfterPowerOffWithoutADisconnectEvent() async {
        controller.setConnected(addr, true)
        coordinator.permitCurrentSession(address: addr, reason: "manual")

        controller.setConnected(addr, false)
        coordinator.bluetoothPoweredOff()
        #expect(!controller.observed.contains(addr))

        // The device reconnects before the first post-power-on read.
        controller.setConnected(addr, true)
        coordinator.sweepBlockedConnected(reason: "power on")
        await coordinator.waitForPendingDisconnects()

        #expect(controller.forceDisconnectCalls == [addr])
        #expect(!controller.isConnected(addr))
    }

    @Test func powerOffEndsAnUnconfirmedManualConnectionAllowance() async {
        coordinator.noteManualConnect(address: addr)
        coordinator.bluetoothPoweredOff()
        await autoConnect()

        #expect(controller.forceDisconnectCalls == [addr])
        #expect(!coordinator.isPermitted(addr))
    }

    @Test func earlyWakeConnectionIsKeptForExactlyOneSession() async {
        let other = "88-c9-e8-fa-73-91"
        controller.add(other, name: "Unselected headset", connected: true)
        blocklist.setBlocked(true, address: other)
        let wake = coordinator.beginWakeAllowance(addresses: [addr])

        controller.setConnected(addr, true)
        coordinator.connectEventReceived(address: addr, name: "Selected headset")
        coordinator.sweepBlockedConnected(reason: "wake")
        await coordinator.waitForPendingDisconnects()

        #expect(controller.isConnected(addr))
        #expect(!coordinator.isPermitted(addr))
        #expect(controller.forceDisconnectCalls == [other])
        let kept = await coordinator.connectWithWakeAllowance(address: addr, id: wake) {
            controller.isConnected(addr)
        }
        #expect(kept)
        #expect(coordinator.isPermitted(addr))

        controller.setConnected(addr, false)
        coordinator.deviceDisconnected(address: addr)
        await autoConnect()
        #expect(controller.forceDisconnectCalls == [other, addr])
    }

    @Test func wakeWaitsWhenBluetoothAlreadyReceivedTheDisconnectRequest() async {
        let (disconnectStarted, commandSent) = AsyncStream<Void>.makeStream()
        let (inFlightDisconnect, commandCompleted) = AsyncStream<Void>.makeStream()
        controller.afterDisconnectRequest = {
            commandSent.yield()
            commandSent.finish()
            for await _ in inFlightDisconnect { break }
        }
        controller.setConnected(addr, true)
        coordinator.connectEventReceived(address: addr, name: "Selected headset")
        for await _ in disconnectStarted { break }

        let wake = coordinator.beginWakeAllowance(addresses: [addr])
        let (wakeStarted, wakePreparing) = AsyncStream<Void>.makeStream()
        let restoration = Task {
            wakePreparing.yield()
            wakePreparing.finish()
            return await coordinator.connectWithWakeAllowance(address: addr, id: wake) {
                #expect(!controller.isConnected(addr))
                controller.setConnected(addr, true)
                return true
            }
        }
        for await _ in wakeStarted { break }
        commandCompleted.yield()
        commandCompleted.finish()

        #expect(await restoration.value)
        #expect(coordinator.isPermitted(addr))
        #expect(controller.isConnected(addr))
        #expect(controller.forceDisconnectCalls == [addr])
    }

    @Test func cancelledWakeRechecksItsLinkWithoutClearingAManualAllowance() async {
        let other = "88-c9-e8-fa-73-91"
        controller.add(other)
        blocklist.setBlocked(true, address: other)
        coordinator.noteManualConnect(address: other)
        let wake = coordinator.beginWakeAllowance(addresses: [addr, other])
        controller.setConnected(addr, true)
        coordinator.connectEventReceived(address: addr, name: "Selected headset")
        await coordinator.waitForPendingDisconnects()
        #expect(controller.forceDisconnectCalls.isEmpty)

        coordinator.endWakeAllowance(wake)
        clock.advance(by: coordinator.linkSettleDelay + 0.1)
        await coordinator.waitForPendingDisconnects()

        #expect(controller.forceDisconnectCalls == [addr])
        #expect(coordinator.permitsBatteryRead(address: other))
        #expect(!coordinator.isPermitted(addr))
    }

    @Test func cancelledWakeDoesNotPermitALateConnectionResult() async {
        let (started, startedSignal) = AsyncStream<Void>.makeStream()
        let (completion, completeSignal) = AsyncStream<Void>.makeStream()
        let wake = coordinator.beginWakeAllowance(addresses: [addr])
        let connection = Task {
            await coordinator.connectWithWakeAllowance(address: addr, id: wake) {
                startedSignal.yield()
                startedSignal.finish()
                for await _ in completion { break }
                controller.setConnected(addr, true)
                return true
            }
        }
        for await _ in started { break }

        coordinator.endWakeAllowance(wake)
        completeSignal.yield()
        completeSignal.finish()

        #expect(await connection.value == false)
        #expect(!coordinator.isPermitted(addr))
        clock.advance(by: coordinator.linkSettleDelay + 0.1)
        await coordinator.waitForPendingDisconnects()
        #expect(controller.forceDisconnectCalls == [addr])
    }

    @Test func oldWakeCleanupCannotClearANewerAllowance() async {
        let oldWake = coordinator.beginWakeAllowance(addresses: [addr])
        coordinator.endWakeAllowance(oldWake)
        let newWake = coordinator.beginWakeAllowance(addresses: [addr])
        coordinator.endWakeAllowance(oldWake)
        controller.setConnected(addr, true)
        coordinator.connectEventReceived(address: addr, name: "Selected headset")
        await coordinator.waitForPendingDisconnects()
        let confirmed = await coordinator.connectWithWakeAllowance(address: addr, id: newWake) {
            controller.isConnected(addr)
        }
        #expect(confirmed)
        #expect(coordinator.isPermitted(addr))
        #expect(controller.forceDisconnectCalls.isEmpty)
    }

    @Test func wakeSweepRespectsProtectedConnections() async {
        let other = "88-c9-e8-fa-73-91"
        controller.add(other, name: "WH-1000XM4", connected: true)
        blocklist.setBlocked(true, address: other)
        controller.setConnected(addr, true)
        coordinator.permitCurrentSession(address: addr, reason: "connected when blocked")

        coordinator.sweepBlockedConnected(reason: "wake")
        await coordinator.waitForPendingDisconnects()
        #expect(controller.isConnected(addr))
        #expect(controller.forceDisconnectCalls == [other])
        #expect(controller.connectionChecks == [[addr, other]])
    }

    @Test func sweepEndsSessionOfDeviceSeenDisconnected() async {
        controller.setConnected(addr, true)
        coordinator.permitCurrentSession(address: addr, reason: "manual")
        controller.setConnected(addr, false)
        coordinator.sweepBlockedConnected(reason: "periodic")
        await coordinator.waitForPendingDisconnects()
        #expect(!coordinator.isPermitted(addr))
        #expect(!controller.observed.contains(addr))
    }

    @Test func eventBeforeLinkIsUpIsRechecked() async {
        coordinator.connectEventReceived(address: addr, name: "Anker PowerConf S3")
        #expect(coordinator.pendingRecheckCount == 1)
        controller.setConnected(addr, true)
        clock.advance(by: coordinator.linkSettleDelay + 0.1)
        await coordinator.waitForPendingDisconnects()
        #expect(controller.forceDisconnectCalls == [addr])
    }

    @Test func reconnectReportedByFreshProbeIsBlockedEvenWhenLocalStateStaysDisconnected() async {
        await autoConnect()
        clock.advance(by: 0.2)
        coordinator.connectEventReceived(address: addr, name: "Anker PowerConf S3")
        #expect(!controller.isConnected(addr))
        controller.probedConnectionStates[addr] = true

        clock.advance(by: coordinator.linkSettleDelay + 0.1)
        await coordinator.waitForPendingDisconnects()

        #expect(controller.forceDisconnectCalls == [addr, addr])
        #expect(!controller.isConnected(addr))
    }

    @Test func sweepFindsAReconnectWithNoEventAndStaleLocalState() async {
        await autoConnect()
        controller.probedConnectionStates[addr] = true
        #expect(!controller.isConnected(addr))

        coordinator.sweepBlockedConnected(reason: "periodic")
        await coordinator.waitForPendingDisconnects()

        #expect(controller.forceDisconnectCalls == [addr, addr])
        #expect(!controller.isConnected(addr))
    }

    @Test func unavailableSweepDoesNotEndAPermittedSession() async {
        controller.setConnected(addr, true)
        coordinator.permitCurrentSession(address: addr, reason: "manual")
        controller.setConnected(addr, false)
        controller.connectionProbeUnavailable = true

        coordinator.sweepBlockedConnected(reason: "periodic")
        await coordinator.waitForPendingDisconnects()

        #expect(coordinator.isPermitted(addr))
        #expect(controller.observed.contains(addr))
        #expect(controller.forceDisconnectCalls.isEmpty)

        controller.connectionProbeUnavailable = false
        coordinator.sweepBlockedConnected(reason: "periodic")
        await coordinator.waitForPendingDisconnects()
        #expect(!coordinator.isPermitted(addr))
    }

    @Test func failedDisconnectIsRetried() async {
        controller.disconnectSucceeds = false
        controller.afterDisconnectRequest = {
            #expect(notifier.blocked.isEmpty)
            #expect(controller.isConnected(addr))
        }
        await autoConnect()
        #expect(coordinator.pendingRecheckCount == 1)
        #expect(notifier.blocked.isEmpty)
        controller.disconnectSucceeds = true
        clock.advance(by: coordinator.failedDisconnectRetryDelay + 0.1)
        await coordinator.waitForPendingDisconnects()
        #expect(controller.forceDisconnectCalls.count == 2)
        #expect(!controller.isConnected(addr))
        #expect(notifier.blocked == [addr])
        controller.afterDisconnectRequest = nil
    }

    @Test func sweepCompletingAnEventRetryStillOffersConnectOnceOnlyOnce() async {
        controller.disconnectSucceeds = false
        await autoConnect()
        #expect(notifier.blocked.isEmpty)

        controller.disconnectSucceeds = true
        coordinator.sweepBlockedConnected(reason: "periodic")
        await coordinator.waitForPendingDisconnects()
        clock.advance(by: coordinator.failedDisconnectRetryDelay + 0.1)
        await coordinator.waitForPendingDisconnects()

        #expect(notifier.blocked == [addr])
        #expect(controller.forceDisconnectCalls == [addr, addr])
    }

    @Test func followUpCanConfirmADisconnectWithoutSendingASecondClose() async {
        controller.disconnectSucceeds = false
        await autoConnect()
        #expect(notifier.blocked.isEmpty)

        controller.probedConnectionStates[addr] = false
        clock.advance(by: coordinator.failedDisconnectRetryDelay + 0.1)
        await coordinator.waitForPendingDisconnects()

        #expect(notifier.blocked == [addr])
        #expect(controller.forceDisconnectCalls == [addr])
    }

    @Test func stateChangeEmittedForEveryConnectEvent() async {
        var count = 0
        let sub = coordinator.events.sink { if case .stateChanged = $0 { count += 1 } }
        blocklist.setBlocked(false, address: addr)
        controller.setConnected(addr, true)
        coordinator.connectEventReceived(address: addr, name: "x")
        #expect(count == 1)
        sub.cancel()
    }
}
