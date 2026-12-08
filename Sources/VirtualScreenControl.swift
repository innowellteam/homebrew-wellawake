import AppKit

extension AppDelegate {
    @objc func toggleVirtualScreen() {
        let enable = !UserDefaults.standard.bool(forKey: virtualScreenKey)
        UserDefaults.standard.set(enable, forKey: virtualScreenKey)
        let refused = updateScreens(awake: keepingAwake, lidClosed: lidIsClosed())
        refresh()
        guard refused else { return }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "WellAwake couldn't add the virtual screen"
        alert.informativeText = "macOS refused to create it. It uses an unpublished part of macOS, which a macOS update may have changed."
        alert.runModal()
    }

    @objc func bringWindowsBack() {
        windowRecovery.bringAllWindowsBack()
    }

    // Every 2 seconds, so a closed lid gets its screen before the built-in screen could sleep and lock the Mac.
    func checkLid() {
        checkAutomaticAwake()
        let closed = lidIsClosed()
        let awake = closed ? sleepDisabled() : keepingAwake
        // The menu's virtual screen counts as an external monitor, so macOS keeps a closed Mac running for
        // it. Unless WellAwake is keeping the Mac awake, closing the lid should still mean sleep.
        if closed, !lidWasClosed, !awake, virtualScreens.hasScreen { sleepNowIfLidClosed() }
        lidWasClosed = closed
        updateScreens(awake: awake, lidClosed: closed)
    }

    // From the 2-second lid check, refresh and the menu. True if macOS refused the menu's virtual screen.
    @discardableResult
    func updateScreens(awake: Bool, lidClosed: Bool) -> Bool {
        let displays = onlineDisplayStates() ?? []
        let realMonitorIDs = Set(displays.filter { !$0.builtIn && !$0.wellAwake }.map(\.id))
        if let lastRealMonitorIDs, lastRealMonitorIDs != realMonitorIDs {
            let existingWindows = windowsOnVirtualBeforeRealChange
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 750_000_000)
                windowRecovery.bringNewWindowsBack(excluding: existingWindows)
            }
        }
        lastRealMonitorIDs = realMonitorIDs
        windowsOnVirtualBeforeRealChange = windowRecovery.windowsOnVirtualScreen()
        if let screen = virtualScreenDisplay(), CGDisplayIsMain(screen) == 0 { virtualScreenWindows = windowRecovery.windowFramesOnVirtualScreen() }
        let plan = screenPlan(virtualScreenTicked: UserDefaults.standard.bool(forKey: virtualScreenKey), keepingAwake: awake, lidClosed: lidClosed,
                              otherMonitor: displays.contains { !$0.builtIn && !$0.wellAwake })
        let refused = virtualScreens.apply(plan, displays: displays, lidScreenSize: builtInScreenSize)
        cursorGuard?.check()
        if lidClosed { fixLidClosedLayout() } else { fixedLidLayout = false }
        keepVirtualScreenOffDockEdge()
        if refused.virtualScreen {
            // Untick it rather than ask again on every check. `toggleVirtualScreen` says why.
            NSLog("WellAwake: macOS refused the virtual screen")
            UserDefaults.standard.set(false, forKey: virtualScreenKey)
            virtualScreenItem.state = .off
        }
        if refused.lidScreen {
            NSLog("WellAwake: macOS refused the lid-closed screen")
            Task { await notifyPhone(title: "WellAwake couldn't add a screen for the closed lid",
                                     message: "So the Mac's own screen is going to sleep, which locks it, and apps that need a screen, such as Claude in Chrome, stop drawing. A macOS update may have changed the unpublished part of macOS that WellAwake uses.",
                                     priority: 4, tag: "warning") }
        }
        if refused.mirror {
            NSLog("WellAwake: macOS refused to mirror the built-in screen to the lid-closed screen")
            Task { await notifyPhone(title: "WellAwake couldn't copy the Mac's own screen",
                                     message: "So when the lid closes, the Mac's windows and menu bar will move onto the Virtual Screen, where they can get in the way of whatever runs there. A macOS update may have changed the unpublished part of macOS that WellAwake uses.",
                                     priority: 4, tag: "warning") }
        }
        if refused.builtInOff {
            NSLog("WellAwake: macOS refused to switch the built-in screen off")
            Task { await notifyPhone(title: "WellAwake couldn't switch the Mac's own screen off",
                                     message: "So it stays on behind the closed lid, and its windows stay on it rather than moving to WellAwake's screen. They keep running. A macOS update may have changed the unpublished part of macOS that WellAwake uses.",
                                     priority: 4, tag: "warning") }
        }
        // No screen of WellAwake's to draw on: put the built-in screen to sleep the old way.
        if lidClosed, awake, !virtualScreens.hasScreen {
            sleepDisplayIfNeeded(lidClosed: true, displays: displays, isKeepingAwake: { true }) {
                let result = run("/usr/bin/pmset", ["displaysleepnow"])
                if result.status != 0 { NSLog("WellAwake: display sleep failed: \(result.output)") }
            }
        }
        screenWatcher.check(virtualScreen: virtualScreenDisplay())
        return refused.virtualScreen
    }

    // Check on every display update: macOS can restore an old position or rearrange displays later.
    func keepVirtualScreenOffDockEdge() {
        CFPreferencesAppSynchronize("com.apple.dock" as CFString)
        guard let value = CFPreferencesCopyAppValue("orientation" as CFString, "com.apple.dock" as CFString) as? String,
              let dock = DockSide(rawValue: value), let screen = virtualScreenDisplay(),
              CGDisplayIsActive(screen) != 0 else { return }
        let physical = (onlineDisplayStates() ?? []).filter { !$0.wellAwake && CGDisplayIsActive($0.id) != 0 }
            .map { CGDisplayBounds($0.id) }
        guard let origin = virtualScreenOrigin(virtual: CGDisplayBounds(screen), physical: physical, dock: dock) else { return }
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success else { return }
        guard CGConfigureDisplayOrigin(config, screen, Int32(origin.x), Int32(origin.y)) == .success else {
            CGCancelDisplayConfiguration(config)
            return
        }
        if CGCompleteDisplayConfiguration(config, .forSession) != .success {
            NSLog("WellAwake: couldn't move the Virtual Screen away from the Dock")
        }
    }

    // The first time the lid closes with a set of screens, macOS can make the menu's Virtual Screen the
    // main screen and move every window and the menu bar onto it, into whatever runs or is recorded there.
    // It does this with the lid screen standing in, and with a monitor plugged in. Putting the monitor, or
    // else the lid screen, at the top left makes it the main screen again for this session. Then the
    // windows go back: the Virtual Screen's own to it, and the rest off it onto the new main screen.
    func fixLidClosedLayout() {
        guard !fixedLidLayout, let screen = virtualScreenDisplay(), CGDisplayIsMain(screen) != 0 else { return }
        let monitor = onlineDisplayStates()?.first { !$0.builtIn && !$0.wellAwake && CGDisplayIsActive($0.id) != 0 }?.id
        let lidScreen = (virtualScreens.lidScreen?.displayID).flatMap { CGDisplayIsActive($0) != 0 ? $0 : nil }
        guard let main = monitor ?? lidScreen else { return }
        fixedLidLayout = true
        guard makeMainScreen(main, withOnTheRight: screen) else {
            NSLog("WellAwake: macOS refused to make \(monitor == nil ? "the lid-closed screen" : "the monitor") the main screen")
            Task { await notifyPhone(title: "WellAwake couldn't move the Mac's windows off the Virtual Screen",
                                     message: "macOS put them and the menu bar there when the lid closed, where they get in the way of whatever runs there. A macOS update may have changed how WellAwake arranges screens.",
                                     priority: 4, tag: "warning") }
            return
        }
        let own = virtualScreenWindows
        NSLog("WellAwake: the Virtual Screen became the main screen when the lid closed, so made \(monitor == nil ? "the lid-closed screen" : "the monitor") the main screen, and returning \(own.count) windows to the Virtual Screen")
        Task { @MainActor in
            // macOS moves and resizes windows for a few seconds after the screens change, so keep at it.
            try? await Task.sleep(nanoseconds: 750_000_000)
            var missing = windowRecovery.notOnVirtualScreen(Set(own.keys))
            for _ in 0..<10 where !missing.isEmpty {
                guard windowRecovery.returnToVirtualScreen(own.filter { missing.contains($0.key) }) else {
                    NSLog("WellAwake: no Accessibility permission to move windows back onto the virtual screen")
                    await notifyPhone(title: "WellAwake couldn't move windows back onto the Virtual Screen",
                                      message: "Closing the lid moved them onto another screen. WellAwake needs Accessibility permission to move them back: turn it on under System Settings > Privacy & Security > Accessibility.",
                                      priority: 4, tag: "warning")
                    return
                }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                missing = windowRecovery.notOnVirtualScreen(Set(own.keys))
            }
            if !missing.isEmpty {
                NSLog("WellAwake: \(missing.count) of \(own.count) windows didn't go back onto the virtual screen")
                await notifyPhone(title: "WellAwake couldn't move \(missing.count) window\(missing.count == 1 ? "" : "s") back onto the Virtual Screen",
                                  message: "Closing the lid moved them onto another screen, and they didn't move back. Open the lid and move them back yourself.",
                                  priority: 4, tag: "warning")
            }
            windowRecovery.bringNewWindowsBack(excluding: Set(own.keys), to: main)
        }
    }
}
