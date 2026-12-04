import AppKit

extension AppDelegate {
    // Alerts only go out while sleep is disabled: that's when the Mac might be shut in a bag.
    func checkHeat() {
        refresh()
        let state = ProcessInfo.processInfo.thermalState
        if state.rawValue < ProcessInfo.ThermalState.serious.rawValue {
            if alertedState != .nominal {
                alertedState = .nominal
                Task { await notifyPhone(title: "Your Mac has cooled down", message: "Heat is back to \(state.label.lowercased()).", priority: 3, tag: "white_check_mark") }
            }
            return
        }
        guard state.rawValue > alertedState.rawValue, sleepDisabled() else { return }
        alertedState = state

        guard state == .critical else {
            Task { await notifyPhone(title: "Your Mac is running hot", message: "macOS is slowing it down to cool off. If it's in a bag, give it some air.", priority: 4, tag: "thermometer") }
            return
        }
        guard UserDefaults.standard.bool(forKey: sleepWhenCriticalKey) else {
            Task { await notifyPhone(title: "Your Mac is critically hot", message: "Sleep is still disabled. macOS will shut it down if it gets any hotter.", priority: 5, tag: "fire") }
            return
        }
        Task {
            // Alert first: once sleep is back on, a closed Mac goes to sleep and drops off the network.
            await notifyPhone(title: "Your Mac is critically hot", message: "WellAwake turned sleep back on so it can cool down. If the lid is closed it will go to sleep.", priority: 5, tag: "fire")
            logSessionEvent("critical_heat_sleep_requested")
            switch restoreSleepForHeat(recovery: { recovery?.set(false) == true }, emergency: { guard trySetSleepDisabled(false) else { return false }; sleepNowIfLidClosed(); return true }) {
            case .recovered:
                ownsSleepOverride = false
            case .emergency:
                break
            case .failed:
                logSessionEvent("critical_heat_sleep_failed")
                await notifyPhone(title: "WellAwake couldn't turn sleep back on", message: "The sleep command failed. Your Mac is still awake and critically hot.", priority: 5, tag: "warning")
            }
            refresh()
        }
    }
}
