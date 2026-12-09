import Testing
@testable import BluetoothControl

@MainActor
struct UpdateInstallationTests {
    @Test func aRequestedRelaunchWaitsOnlyWhileBluetoothIsBusy() {
        let activity = Activity()
        let installation = UpdateInstallation(activity: activity)
        var continuations = 0
        #expect(!installation.postponeIfBusy { continuations += 1 })
        let finishConnection = activity.begin("Test connection")
        #expect(installation.postponeIfBusy { continuations += 1 })
        installation.installIfIdle()
        #expect(continuations == 0)
        finishConnection()
        installation.installIfIdle()
        installation.installIfIdle()
        #expect(continuations == 1)
    }

    @Test func installationWaitsForAllBluetoothActionsAndRunsOnce() {
        let activity = Activity()
        let installation = UpdateInstallation(activity: activity)
        let finishConnection = activity.begin("Test connection")
        let finishPowerChange = activity.begin("Test power change")
        var installations = 0

        installation.schedule(isAllowed: { true }) { installations += 1 }
        installation.installIfIdle()
        #expect(installations == 0)
        finishConnection()
        installation.installIfIdle()
        #expect(installations == 0)
        finishPowerChange()
        installation.installIfIdle()
        installation.installIfIdle()
        #expect(installations == 1)
    }

    @Test func aCancelledUpdateOrWithdrawnOptInDoesNotRelaunch() {
        let installation = UpdateInstallation(activity: Activity())
        var automaticallyInstall = true
        var installations = 0
        installation.schedule(isAllowed: { automaticallyInstall }) { installations += 1 }
        automaticallyInstall = false
        installation.installIfIdle()
        #expect(installations == 0)
        installation.cancel()
        automaticallyInstall = true
        installation.installIfIdle()
        #expect(installations == 0)
    }
}
