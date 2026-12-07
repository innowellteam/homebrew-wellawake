import Foundation

@main
struct AutomaticAwakeTests {
    static func main() {
        func eligible(ac: Bool, battery: Bool, onAC: Bool, onBattery: Bool, display: Bool = true) -> Bool {
            shouldStayAwakeAutomatically(enabledOnAC: ac, enabledOnBattery: battery, onACPower: onAC,
                                          onBatteryPower: onBattery, hasExternalDisplay: display)
        }
        precondition(eligible(ac: true, battery: false, onAC: true, onBattery: false))
        precondition(!eligible(ac: false, battery: false, onAC: true, onBattery: false))
        precondition(!eligible(ac: true, battery: false, onAC: false, onBattery: true))
        precondition(!eligible(ac: false, battery: false, onAC: false, onBattery: true))
        precondition(eligible(ac: false, battery: true, onAC: false, onBattery: true))
        precondition(!eligible(ac: false, battery: true, onAC: false, onBattery: true, display: false))
        precondition(!eligible(ac: true, battery: false, onAC: false, onBattery: false))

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
