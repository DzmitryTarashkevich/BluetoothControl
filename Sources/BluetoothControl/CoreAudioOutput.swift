import Combine
import CoreAudio
import Foundation

@MainActor
struct CoreAudioOutput: AudioOutputRouting {
    private let system = AudioObjectID(kAudioObjectSystemObject)
    private var defaultOutput = property(kAudioHardwarePropertyDefaultOutputDevice)

    var output: AudioOutput? {
        guard let device = read(system, defaultOutput, as: AudioObjectID(0)),
              device != kAudioObjectUnknown, let uid = uid(of: device) else { return nil }
        let transport = read(device, property(kAudioDevicePropertyTransportType), as: UInt32(0))
        let bluetooth = transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE
        return AudioOutput(uid: uid, bluetoothAddress: AudioOutput.bluetoothAddress(for: uid, isBluetooth: bluetooth))
    }

    nonisolated func observeOutputChanges(_ changed: @escaping @MainActor () -> Void) -> AnyCancellable? {
        let listener: @convention(block) (UInt32, UnsafePointer<AudioObjectPropertyAddress>) -> Void = { _, _ in
            MainActor.assumeIsolated { changed() }
        }
        var address = property(kAudioHardwarePropertyDefaultOutputDevice)
        let status = AudioObjectAddPropertyListenerBlock(system, &address, .main, listener)
        guard status == noErr else {
            log.error("Could not observe the default audio output: \(status)")
            return nil
        }
        return AnyCancellable {
            var address = property(kAudioHardwarePropertyDefaultOutputDevice)
            let status = AudioObjectRemovePropertyListenerBlock(system, &address, .main, listener)
            if status != noErr { log.error("Could not stop observing the default audio output: \(status)") }
        }
    }

    func restoreOutput(_ uid: String, replacing currentUID: String) -> Bool {
        var originalUID = uid as CFString
        var original = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var translate = property(kAudioHardwarePropertyTranslateUIDToDevice)
        let result = withUnsafePointer(to: &originalUID) { qualifier in
            AudioObjectGetPropertyData(system, &translate, UInt32(MemoryLayout<CFString>.size),
                                       qualifier, &size, &original)
        }
        guard result == noErr, original != kAudioObjectUnknown,
              read(original, property(kAudioDevicePropertyDeviceIsAlive), as: UInt32(0)) == 1,
              read(original, property(kAudioDevicePropertyDeviceCanBeDefaultDevice,
                                      scope: kAudioObjectPropertyScopeOutput), as: UInt32(0)) == 1,
              output?.uid == currentUID else { return false }
        var address = defaultOutput
        return AudioObjectSetPropertyData(system, &address, 0, nil, size, &original) == noErr
    }

    private func uid(of device: AudioObjectID) -> String? {
        let value = read(device, property(kAudioDevicePropertyDeviceUID), as: Optional<Unmanaged<CFString>>.none)
        return (value ?? nil)?.takeRetainedValue() as String?
    }

    private func read<Value>(_ device: AudioObjectID, _ property: AudioObjectPropertyAddress, as initial: Value) -> Value? {
        var address = property
        var value = initial
        var size = UInt32(MemoryLayout<Value>.size)
        let status = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(device, &address, 0, nil, &size, $0)
        }
        return status == noErr ? value : nil
    }
}

private func property(_ selector: AudioObjectPropertySelector,
                      scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
}
