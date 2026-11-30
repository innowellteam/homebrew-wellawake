import AppKit

// WellAwake's command line, through the `wellawake` script brew links into its bin folder (bin/wellawake
// in this repo), so scripts and agents can drive the Virtual Screen without BetterDisplay:
//   wellawake screen on|off|where
//   wellawake record FILE [SECONDS]
// Nil for anything else, which starts the menu bar app as usual (brew services runs it with no arguments).
func runCommand(_ arguments: [String]) -> Int32? {
    switch arguments.first {
    case "screen": return screenCommand(Array(arguments.dropFirst()))
    case "record": return recordCommand(Array(arguments.dropFirst()))
    case "help": print(commandUsage); return 0
    case let word? where !word.hasPrefix("-"):
        fputs(commandUsage + "\n", stderr)
        return 2
    default: return nil
    }
}

let commandUsage = """
    usage: wellawake screen on      add the Virtual Screen (1920x1080) and print where it is
           wellawake screen off     remove it
           wellawake screen where   print its bounds as "left, top, right, bottom", for AppleScript's
                                    `set bounds of window` (e.g. to move a Chrome window onto it)
           wellawake record FILE [SECONDS]
                                    record it to FILE (.mp4, 30 fps) until Ctrl-C, kill -INT or SECONDS
    The menu bar app must be running. To keep a recording going with the lid closed, keep the Mac awake
    too (click the menu bar icon).
    """

// The app's settings, written from this separate process. Through CFPreferences with the app's ID, so it
// doesn't matter how this binary was started.
private let appID = "org.innowell.wellawake" as CFString

private func virtualScreenTicked() -> Bool {
    CFPreferencesAppSynchronize(appID)
    return CFPreferencesGetAppBooleanValue(virtualScreenKey as CFString, appID, nil)
}

private func setVirtualScreenTicked(_ ticked: Bool) {
    CFPreferencesSetAppValue(virtualScreenKey as CFString, ticked as CFBoolean, appID)
    CFPreferencesAppSynchronize(appID)
}

// In the global coordinates AppleScript uses: from the top left of the main screen, y going down.
private func boundsText(_ display: CGDirectDisplayID) -> String {
    let b = CGDisplayBounds(display)
    return "\(Int(b.minX)), \(Int(b.minY)), \(Int(b.maxX)), \(Int(b.maxY))"
}

private func appIsRunning() -> Bool {
    NSRunningApplication.runningApplications(withBundleIdentifier: appID as String).contains { $0.processIdentifier != getpid() }
}

private func screenCommand(_ arguments: [String]) -> Int32 {
    guard arguments.count == 1, ["on", "off", "where"].contains(arguments[0]) else {
        fputs(commandUsage + "\n", stderr)
        return 2
    }
    if arguments[0] == "where" {
        guard let screen = virtualScreenDisplay() else {
            fputs("wellawake: the Virtual Screen is off. Turn it on with: wellawake screen on\n", stderr)
            return 1
        }
        print(boundsText(screen))
        return 0
    }
    let on = arguments[0] == "on"
    guard appIsRunning() else {
        fputs("wellawake: the WellAwake menu bar app isn't running. Open WellAwake from Applications, or if you installed it with brew: brew services start innowellteam/wellawake/wellawake\n", stderr)
        return 1
    }
    setVirtualScreenTicked(on)
    // The app checks every 2 seconds.
    let deadline = Date().addingTimeInterval(10)
    while Date() < deadline {
        let screen = virtualScreenDisplay()
        if on, let screen {
            print("Virtual Screen on at \(boundsText(screen))")
            return 0
        }
        if !on, screen == nil {
            print("Virtual Screen off")
            return 0
        }
        // WellAwake unticks it when macOS refuses to make it.
        if on, !virtualScreenTicked() {
            fputs("wellawake: macOS refused to make the Virtual Screen. It uses an unpublished part of macOS, which a macOS update may have changed.\n", stderr)
            return 1
        }
        Thread.sleep(forTimeInterval: 0.25)
    }
    fputs("wellawake: the menu bar app didn't turn the Virtual Screen \(on ? "on" : "off") within 10 seconds\n", stderr)
    return 1
}

private func recordCommand(_ arguments: [String]) -> Int32 {
    guard (1...2).contains(arguments.count), arguments.count == 1 || Double(arguments[1]).map({ $0 > 0 }) == true else {
        fputs(commandUsage + "\n", stderr)
        return 2
    }
    guard let screen = virtualScreenDisplay() else {
        fputs("wellawake: the Virtual Screen is off. Turn it on with: wellawake screen on\n", stderr)
        return 1
    }
    let output = URL(fileURLWithPath: arguments[0])
    try? FileManager.default.removeItem(at: output)
    let recorder = ScreenRecorder(output: output, display: screen)
    // macOS reports screen changes only to a running app. This one has no Dock icon or menu bar.
    NSApplication.shared.setActivationPolicy(.prohibited)
    recorder.start(seconds: arguments.count == 2 ? Double(arguments[1]) : nil)
    NSApp.run()
    return 0
}
