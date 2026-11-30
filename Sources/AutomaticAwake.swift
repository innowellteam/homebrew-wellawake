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

    mutating func manualToggle(currentlyAwake: Bool, eligible: Bool) -> Bool {
        let target = !currentlyAwake
        if eligible {
            lastEligible = true
            manuallyOverridden = true
            ownsAwake = false
        }
        return target
    }

    mutating func recordAutomaticChange(to awake: Bool, succeeded: Bool) {
        guard succeeded else { return }
        ownsAwake = awake
    }
}

func shouldStayAwakeAutomatically(enabled: Bool, onACPower: Bool, hasExternalDisplay: Bool) -> Bool {
    enabled && onACPower && hasExternalDisplay
}
