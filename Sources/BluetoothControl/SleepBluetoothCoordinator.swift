import Foundation

/// Owns one sleep/wake cycle; duplicate notifications must not overwrite the original state.
@MainActor
final class SleepBluetoothCoordinator {
    private let setPower: (Bool) -> Void
    private var sleeping = false
    private var restoreOnWake = false

    init(setPower: @escaping (Bool) -> Void) {
        self.setPower = setPower
    }

    func sleep(enabled: Bool, poweredOn: Bool, pendingPower: Bool? = nil, canToggle: Bool) {
        guard !sleeping else { return }
        sleeping = true
        restoreOnWake = enabled && canToggle && (pendingPower ?? poweredOn)
        if restoreOnWake { setPower(false) }
    }

    func wake() {
        guard sleeping else { return }
        sleeping = false
        let shouldRestore = restoreOnWake
        restoreOnWake = false
        if shouldRestore { setPower(true) }
    }
}
