import Foundation
import Testing
import Darwin
@testable import BluetoothControl

struct BatteryProbeRunnerTests {
    private func fixture(_ body: String) throws -> URL {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent(".build/probe-tests/\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent("probe.sh")
        try ("#!/bin/sh\n" + body + "\n").write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        return url
    }
    private func remove(_ url: URL) { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

    @Test func capturesOutputAndRejectsNonzeroExit() throws {
        let good = try fixture(#"printf 'aa-bb-cc-dd-ee-ff 70 - - -\n'"#)
        let bad = try fixture("""
        printf 'partial'
        exit 7
        """)
        defer { remove(good); remove(bad) }
        let runner = BatteryProbeRunner()
        #expect(runner.read(good) == .success("aa-bb-cc-dd-ee-ff 70 - - -\n"))
        #expect(runner.read(bad) == .failed(7))
        #expect(runner.read(nil) == .unavailable)
    }

    @Test func killsAndReapsChildThatIgnoresTerminate() throws {
        let url = try fixture("""
        trap '' TERM
        printf '%s' "$$" > "$0.pid"
        exec /bin/sleep 30
        """)
        defer { remove(url) }
        let runner = BatteryProbeRunner()
        let started = Date()
        let result = runner.read(url, timeout: 2)
        #expect(result == .timedOut)
        let text = try String(contentsOfFile: url.path + ".pid", encoding: .utf8)
        let pid = try #require(Int32(text))
        let survived = kill(pid, 0) == 0
        if survived { _ = kill(pid, SIGKILL) }
        #expect(result == .timedOut)
        #expect(!survived)
        #expect(Date().timeIntervalSince(started) < 5)
    }

    @Test func largeOutputCannotBlockPipeOrExceedCaptureLimit() throws {
        let url = try fixture("/usr/bin/yes '0123456789' | /usr/bin/head -c 131072")
        defer { remove(url) }
        #expect(BatteryProbeRunner().read(url, outputLimit: 1024) == .outputLimit)
    }
}
