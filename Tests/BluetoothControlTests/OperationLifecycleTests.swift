import Foundation
import Testing
@testable import BluetoothControl

@MainActor
struct OperationLifecycleTests {
    @Test func replacementKeepsBusyAndCancellationOwnership() async {
        let runner = DeviceOperationRunner()
        var firstStarted = false
        var replacementStarted = false
        var replacementCancelled = false
        var completed: [String] = []
        runner.run("device", operation: {
            firstStarted = true
            try? await Task.sleep(for: .seconds(30))
        }, completion: { completed.append("first") })
        while !firstStarted { await Task.yield() }
        runner.run("device", operation: {
            replacementStarted = true
            do { try await Task.sleep(for: .seconds(30)) }
            catch { replacementCancelled = true }
        }, completion: { completed.append("replacement") })
        while !replacementStarted { await Task.yield() }
        for _ in 0..<20 { await Task.yield() }
        #expect(runner.isBusy("device"))
        #expect(completed.isEmpty)
        runner.cancelAll()
        for _ in 0..<100 where runner.isBusy("device") { await Task.yield() }
        #expect(replacementCancelled)
        #expect(!runner.isBusy("device"))
        #expect(completed == ["replacement"])
    }

    @Test func independentDevicesCompleteSeparately() async {
        let runner = DeviceOperationRunner()
        var release = false
        runner.run("slow", operation: { while !release { await Task.yield() } })
        runner.run("fast", operation: {})
        for _ in 0..<50 where runner.isBusy("fast") { await Task.yield() }
        #expect(!runner.isBusy("fast"))
        #expect(runner.isBusy("slow"))
        release = true
        for _ in 0..<50 where runner.isBusy("slow") { await Task.yield() }
        #expect(!runner.isBusy("slow"))
    }

    @Test func cancellingOnePowerWaiterDoesNotCompleteAnother() async {
        let waiters = PowerOnWaiters()
        var secondFinished = false
        let first = Task { await waiters.wait(timeout: .seconds(30)) }
        let second = Task {
            let result = await waiters.wait(timeout: .seconds(30))
            secondFinished = true
            return result
        }
        for _ in 0..<20 { await Task.yield() }
        first.cancel()
        #expect(await first.value == false)
        for _ in 0..<20 { await Task.yield() }
        #expect(!secondFinished)
        waiters.resolveAll(poweredOn: true)
        #expect(await second.value)
    }

    @Test func timingOutOnePowerWaiterPreservesLaterWaiter() async {
        let waiters = PowerOnWaiters()
        let first = Task { await waiters.wait(timeout: .milliseconds(10)) }
        let second = Task { await waiters.wait(timeout: .seconds(30)) }
        #expect(await first.value == false)
        waiters.resolveAll(poweredOn: true)
        #expect(await second.value)
    }

    @Test func cancelledBeforeRegistrationDoesNotLeaveWaiter() async {
        let waiters = PowerOnWaiters()
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await waiters.wait(timeout: .seconds(30))
        }
        #expect(await task.value == false)
        waiters.resolveAll(poweredOn: true)
    }
}
