import Foundation
import Testing
@testable import BluetoothControl

struct BatteryProbeCacheTests {
    private let now = Date(timeIntervalSince1970: 1000)

    @Test func missesBackOffAndDisconnectStartsANewSession() {
        var cache = BatteryProbeCache()
        cache.reconcile(connected: ["a"])
        let began1 = cache.beginIfNeeded(address: "a", at: now)
        #expect(began1)
        cache.finish(levels: [:], at: now)
        let began2 = cache.beginIfNeeded(address: "a", at: now.addingTimeInterval(3))
        #expect(!began2)
        let began3 = cache.beginIfNeeded(address: "a", at: now.addingTimeInterval(4))
        #expect(began3)
        cache.finish(levels: [:], at: now.addingTimeInterval(4))
        let began4 = cache.beginIfNeeded(address: "a", at: now.addingTimeInterval(18))
        #expect(!began4)
        let began5 = cache.beginIfNeeded(address: "a", at: now.addingTimeInterval(19))
        #expect(began5)
        cache.finish(levels: [:], at: now.addingTimeInterval(19))
        let began6 = cache.beginIfNeeded(address: "a", at: now.addingTimeInterval(78))
        #expect(!began6)
        cache.reconcile(connected: [])
        cache.reconcile(connected: ["a"])
        let began7 = cache.beginIfNeeded(address: "a", at: now.addingTimeInterval(79))
        #expect(began7)
    }

    @Test func repeatedUnsupportedReadsStayAtFiveMinuteBackoff() {
        var cache = BatteryProbeCache()
        cache.reconcile(connected: ["a"])
        for seconds in [0.0, 4, 19, 79, 379, 679] {
            let started = cache.beginIfNeeded(address: "a", at: now.addingTimeInterval(seconds))
            #expect(started)
            cache.finish(levels: [:], at: now.addingTimeInterval(seconds))
        }
        let tooEarly = cache.beginIfNeeded(address: "a", at: now.addingTimeInterval(978))
        #expect(!tooEarly)
        let ready = cache.beginIfNeeded(address: "a", at: now.addingTimeInterval(979))
        #expect(ready)
    }

    @Test func expiredProbeValuesDoNotMaskOtherBatterySources() {
        var cache = BatteryProbeCache()
        cache.reconcile(connected: ["a", "b"])
        let began8 = cache.beginIfNeeded(address: "a", at: now)
        #expect(began8)
        let began9 = cache.beginIfNeeded(address: "b", at: now)
        #expect(!began9)
        cache.finish(levels: ["a": BatteryInfo(single: 70), "b": BatteryInfo(single: 40)], at: now)
        #expect(cache.level(for: "a", at: now)?.single == 70)
        #expect(cache.level(for: "b", at: now)?.single == 40)
        let began10 = cache.beginIfNeeded(address: "b", at: now.addingTimeInterval(29))
        #expect(!began10)
        let began11 = cache.beginIfNeeded(address: "b", at: now.addingTimeInterval(30))
        #expect(began11)
        #expect(cache.level(for: "a", at: now.addingTimeInterval(31)) == nil)
        cache.finish(levels: [:], at: now.addingTimeInterval(31))
        #expect(cache.level(for: "a", at: now.addingTimeInterval(599)) == nil)
        #expect(cache.level(for: "a", at: now.addingTimeInterval(600)) == nil)
    }

    @Test func failedHelperDoesNotCountAsADeviceMiss() {
        var cache = BatteryProbeCache()
        cache.reconcile(connected: ["a"])
        let first = cache.beginIfNeeded(address: "a", at: now)
        #expect(first)
        cache.finish(levels: nil, at: now)

        let tooEarly = cache.beginIfNeeded(address: "a", at: now.addingTimeInterval(2))
        let retry = cache.beginIfNeeded(address: "a", at: now.addingTimeInterval(3))
        #expect(!tooEarly)
        #expect(retry)
    }

    @Test func anotherDevicesProbeDoesNotExtendAnActiveBackoff() {
        var cache = BatteryProbeCache()
        cache.reconcile(connected: ["a"])
        let first = cache.beginIfNeeded(address: "a", at: now)
        #expect(first)
        cache.finish(levels: [:], at: now)

        cache.reconcile(connected: ["a", "b"])
        let nextDevice = cache.beginIfNeeded(address: "b", at: now.addingTimeInterval(3))
        #expect(nextDevice)
        cache.finish(levels: [:], at: now.addingTimeInterval(3))

        let originalDevice = cache.beginIfNeeded(address: "a", at: now.addingTimeInterval(6))
        #expect(originalDevice)
    }

    @Test func confirmedDisconnectClearsAReadingBeforeTheSameAddressIsSeenAgain() {
        var cache = BatteryProbeCache()
        cache.reconcile(connected: ["a"])
        let first = cache.beginIfNeeded(address: "a", at: now)
        #expect(first)
        cache.finish(levels: ["a": BatteryInfo(single: 70)], at: now)

        cache.disconnect("a")
        cache.reconcile(connected: ["a"])

        let nextScan = now.addingTimeInterval(3)
        #expect(cache.level(for: "a", at: nextScan) == nil)
        let canReadAgain = cache.beginIfNeeded(address: "a", at: nextScan)
        #expect(canReadAgain)
    }

    @Test func lateResultCannotPopulateANewConnection() {
        var cache = BatteryProbeCache()
        cache.reconcile(connected: ["a"])
        let began12 = cache.beginIfNeeded(address: "a", at: now)
        #expect(began12)
        cache.reconcile(connected: [])
        cache.reconcile(connected: ["a"])
        cache.finish(levels: ["a": BatteryInfo(single: 70)], at: now.addingTimeInterval(1))
        #expect(cache.level(for: "a", at: now.addingTimeInterval(1)) == nil)
        let began13 = cache.beginIfNeeded(address: "a", at: now.addingTimeInterval(4))
        #expect(began13)
    }
}
