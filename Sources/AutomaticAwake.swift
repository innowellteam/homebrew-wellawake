import Foundation

struct AutomaticAwakeMode {
    private(set) var lastEligible: Bool?
    private(set) var ownsAwake = false
    private var manuallyOverridden = false
    private var attemptedEnable = false

    mutating func reconcile(eligible: Bool, sleepDisabled: Bool) -> Bool? {
        if lastEligible != eligible {
            lastEligible = eligible
            manuallyOverridden = false
            attemptedEnable = false
        }

        if !eligible, ownsAwake { return false }
        guard eligible, !manuallyOverridden, !attemptedEnable, !sleepDisabled else { return nil }
        attemptedEnable = true
        return true
    }

    mutating func recordManualChange(succeeded: Bool, eligible: Bool) {
        guard succeeded else { return }
        if lastEligible != eligible {
            lastEligible = eligible
            manuallyOverridden = false
            attemptedEnable = false
        }
        ownsAwake = false
        if eligible { manuallyOverridden = true }
    }

    mutating func recordAutomaticChange(to awake: Bool, succeeded: Bool) {
        guard succeeded else { return }
        ownsAwake = awake
    }
}

func shouldStayAwakeAutomatically(enabledOnAC: Bool, enabledOnBattery: Bool, onACPower: Bool,
                                  onBatteryPower: Bool, hasExternalDisplay: Bool) -> Bool {
    hasExternalDisplay && ((enabledOnAC && onACPower) || (enabledOnBattery && onBatteryPower))
}
