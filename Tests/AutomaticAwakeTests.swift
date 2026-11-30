import Foundation

@main
struct AutomaticAwakeTests {
    static func main() {
        precondition(shouldStayAwakeAutomatically(enabled: true, onACPower: true, hasExternalDisplay: true))
        precondition(!shouldStayAwakeAutomatically(enabled: false, onACPower: true, hasExternalDisplay: true))
        precondition(!shouldStayAwakeAutomatically(enabled: true, onACPower: false, hasExternalDisplay: true))
        precondition(!shouldStayAwakeAutomatically(enabled: true, onACPower: true, hasExternalDisplay: false))

        var mode = AutomaticAwakeMode()
        precondition(mode.reconcile(eligible: true, sleepDisabled: false) == true)
        mode.recordAutomaticChange(to: true, succeeded: true)
        precondition(mode.reconcile(eligible: true, sleepDisabled: true) == nil)
        precondition(mode.reconcile(eligible: false, sleepDisabled: true) == false)
        mode.recordAutomaticChange(to: false, succeeded: true)
        precondition(mode.reconcile(eligible: false, sleepDisabled: false) == nil)

        precondition(mode.reconcile(eligible: true, sleepDisabled: false) == true)
        mode.recordAutomaticChange(to: true, succeeded: true)
        mode.recordManualChange(succeeded: true, eligible: true)
        precondition(mode.reconcile(eligible: true, sleepDisabled: false) == nil)
        precondition(mode.reconcile(eligible: false, sleepDisabled: false) == nil)
        precondition(mode.reconcile(eligible: true, sleepDisabled: false) == true)

        var failedManual = AutomaticAwakeMode()
        precondition(failedManual.reconcile(eligible: true, sleepDisabled: false) == true)
        failedManual.recordAutomaticChange(to: true, succeeded: true)
        failedManual.recordManualChange(succeeded: false, eligible: true)
        precondition(failedManual.reconcile(eligible: false, sleepDisabled: true) == false)

        var manualBeforeConditions = AutomaticAwakeMode()
        manualBeforeConditions.recordManualChange(succeeded: true, eligible: false)
        precondition(manualBeforeConditions.reconcile(eligible: true, sleepDisabled: true) == nil)
        precondition(manualBeforeConditions.reconcile(eligible: false, sleepDisabled: true) == nil)

        var manualChangeDuringDisconnect = AutomaticAwakeMode()
        precondition(manualChangeDuringDisconnect.reconcile(eligible: true, sleepDisabled: false) == true)
        manualChangeDuringDisconnect.recordAutomaticChange(to: true, succeeded: true)
        manualChangeDuringDisconnect.recordManualChange(succeeded: true, eligible: false)
        manualChangeDuringDisconnect.recordManualChange(succeeded: true, eligible: false)
        precondition(manualChangeDuringDisconnect.reconcile(eligible: false, sleepDisabled: true) == nil)

        var timedManual = AutomaticAwakeMode()
        precondition(timedManual.reconcile(eligible: true, sleepDisabled: false) == true)
        timedManual.recordAutomaticChange(to: true, succeeded: true)
        timedManual.recordManualChange(succeeded: true, eligible: true)
        precondition(timedManual.reconcile(eligible: false, sleepDisabled: true) == nil)
        print("automatic awake tests passed")
    }
}
