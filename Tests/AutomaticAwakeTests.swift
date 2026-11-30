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
        precondition(mode.manualToggle(currentlyAwake: true, eligible: true) == false)
        precondition(mode.reconcile(eligible: true, sleepDisabled: false) == nil)
        precondition(mode.reconcile(eligible: false, sleepDisabled: false) == nil)
        precondition(mode.reconcile(eligible: true, sleepDisabled: false) == true)

        var manual = AutomaticAwakeMode()
        precondition(manual.manualToggle(currentlyAwake: false, eligible: true))
        precondition(manual.reconcile(eligible: true, sleepDisabled: true) == nil)
        precondition(manual.reconcile(eligible: false, sleepDisabled: true) == nil)
        print("automatic awake tests passed")
    }
}
