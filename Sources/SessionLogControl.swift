import AppKit

extension AppDelegate {
    @objc func toggleSessionLogging() {
        let wasEnabled = UserDefaults.standard.bool(forKey: sessionLoggingKey)
        if wasEnabled { logSessionEvent("logging_disabled") }
        UserDefaults.standard.set(!wasEnabled, forKey: sessionLoggingKey)
        refresh()
    }

    @objc func showSessionLogs() {
        do {
            try SessionLog.prepareDirectory(SessionLog.directory)
            NSWorkspace.shared.open(SessionLog.directory)
        } catch {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert(error: error)
            alert.runModal()
        }
    }

    func logSessionEvent(_ event: String, awake: Bool? = nil) {
        sessionLog.update(enabled: UserDefaults.standard.bool(forKey: sessionLoggingKey),
                          awake: awake ?? sleepDisabled(), lidClosed: lidIsClosed(),
                          thermalPressure: ProcessInfo.processInfo.thermalState.label,
                          lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
                          event: event, readings: batteryReadings)
    }
}
