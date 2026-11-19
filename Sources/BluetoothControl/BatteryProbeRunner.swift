import Foundation
import Darwin
import os

enum BatteryProbeResult: Equatable {
    case success(String), unavailable, failed(Int32), timedOut, outputLimit, busy, incompleteOutput
}

/// Blocking work stays on a utility worker. The slot is retained until the child exits,
/// including the exceptional case in which SIGKILL has not yet been delivered by the OS.
final class BatteryProbeRunner: @unchecked Sendable {
    private let active = OSAllocatedUnfairLock<Process?>(initialState: nil)

    func read(_ url: URL?, arguments: [String] = [], timeout: TimeInterval = 2,
              outputLimit: Int = 65_536) -> BatteryProbeResult {
        guard let url, FileManager.default.isExecutableFile(atPath: url.path) else { return .unavailable }
        let process = Process()
        guard active.withLock({ current in
            guard current == nil else { return false }
            current = process
            return true
        }) else { return .busy }
        defer {
            if !process.isRunning { clear(process) }
        }
        process.executableURL = url
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        let capture = ProbeCapture(limit: max(0, outputLimit))
        let exited = DispatchSemaphore(value: 0)
        let drained = DispatchSemaphore(value: 0)
        process.terminationHandler = { [weak self] child in
            self?.clear(child)
            exited.signal()
        }
        pipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; drained.signal() }
            else { capture.append(data) }
        }
        defer {
            pipe.fileHandleForReading.readabilityHandler = nil
            try? pipe.fileHandleForReading.close()
            try? pipe.fileHandleForWriting.close()
        }
        do { try process.run() }
        catch { return .unavailable }
        var timedOut = false
        if exited.wait(timeout: .now() + max(0, timeout)) == .timedOut {
            timedOut = true
            process.terminate()
            if exited.wait(timeout: .now() + 0.2) == .timedOut {
                if process.isRunning { _ = kill(process.processIdentifier, SIGKILL) }
                guard exited.wait(timeout: .now() + 1) == .success else { return .timedOut }
            }
        }
        let complete = drained.wait(timeout: .now() + 1) == .success
        if timedOut { return .timedOut }
        if capture.exceeded { return .outputLimit }
        guard process.terminationStatus == 0 else { return .failed(process.terminationStatus) }
        guard complete else { return .incompleteOutput }
        return .success(String(data: capture.data, encoding: .utf8) ?? "")
    }

    private func clear(_ process: Process) {
        active.withLock { if $0 === process { $0 = nil } }
    }
}

private final class ProbeCapture: Sendable {
    private struct State { var data = Data(); var exceeded = false }
    private let state = OSAllocatedUnfairLock(initialState: State())
    private let limit: Int
    init(limit: Int) { self.limit = limit }
    var data: Data { state.withLock { $0.data } }
    var exceeded: Bool { state.withLock { $0.exceeded } }
    func append(_ data: Data) {
        state.withLock {
            let remaining = limit - $0.data.count
            if data.count > remaining { $0.exceeded = true }
            $0.data.append(data.prefix(remaining))
        }
    }
}
