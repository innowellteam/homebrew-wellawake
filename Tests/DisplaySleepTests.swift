import Foundation

func sleepDisabled() -> Bool { false }
func run(_ path: String, _ args: [String]) -> (status: Int32, output: String) { (0, "") }

@main
struct DisplaySleepTests {
    static func main() {
        let internalOn = DisplayState(builtIn: true, asleep: false)
        let internalOff = DisplayState(builtIn: true, asleep: true)
        let externalOn = DisplayState(builtIn: false, asleep: false)
        precondition(shouldSleepDisplays(lidClosed: true, displays: [internalOn]))
        precondition(!shouldSleepDisplays(lidClosed: false, displays: [internalOn]))
        precondition(!shouldSleepDisplays(lidClosed: true, displays: [internalOff]))
        precondition(!shouldSleepDisplays(lidClosed: true, displays: [internalOn, externalOn]))
        precondition(!shouldSleepDisplays(lidClosed: true, displays: [externalOn]))
        precondition(!shouldSleepDisplays(lidClosed: true, displays: []))
        var calls = 0
        let blank = { calls += 1 }
        sleepDisplayIfNeeded(lidClosed: true, displays: [internalOn], isKeepingAwake: { false }, sleepDisplays: blank)
        precondition(calls == 0)
        sleepDisplayIfNeeded(lidClosed: true, displays: [internalOn], isKeepingAwake: { true }, sleepDisplays: blank)
        precondition(calls == 1)
        sleepDisplayIfNeeded(lidClosed: true, displays: [internalOn, externalOn], isKeepingAwake: { true }, sleepDisplays: blank)
        sleepDisplayIfNeeded(lidClosed: false, displays: [internalOn], isKeepingAwake: { true }, sleepDisplays: blank)
        precondition(calls == 1)
        func plan(_ virtual: Bool, _ awake: Bool, _ closed: Bool, other: Bool = false) -> ScreenPlan {
            screenPlan(virtualScreenTicked: virtual, keepingAwake: awake, lidClosed: closed, otherMonitor: other)
        }
        func expect(lid: Bool, mirror: Bool = false, off: Bool, hold: Bool, virtual: Bool) -> ScreenPlan {
            ScreenPlan(virtualScreen: virtual, lidScreen: lid, mirrorBuiltIn: mirror, builtInOff: off, holdDisplayAwake: hold)
        }
        // Lid closed while kept awake: a stand-in screen, the built-in screen off, held awake.
        precondition(plan(false, true, true) == expect(lid: true, off: true, hold: true, virtual: false))
        // With the menu's screen, the stand-in is there with the lid open too, copying the built-in screen,
        // so closing the lid leaves the menu's screen alone.
        precondition(plan(true, true, false) == expect(lid: true, mirror: true, off: false, hold: true, virtual: true))
        precondition(plan(true, true, true) == expect(lid: true, off: true, hold: true, virtual: true))
        // A real monitor on: macOS moves the windows there itself, so no stand-in. Keep it visible
        // while the closed Mac is kept awake, so a portable display retains the lock screen signal.
        precondition(plan(false, true, true, other: true) == expect(lid: false, off: false, hold: true, virtual: false))
        precondition(plan(true, true, true, other: true) == expect(lid: false, off: true, hold: true, virtual: true))
        // With the lid open, a real display follows macOS's display sleep timer, even with the virtual screen enabled.
        precondition(plan(true, true, false, other: true) == expect(lid: false, off: false, hold: false, virtual: true))
        precondition(plan(false, true, false, other: true) == expect(lid: false, off: false, hold: false, virtual: false))
        // If WellAwake stops keeping the Mac awake, the external display sleeps normally too.
        precondition(plan(false, false, true, other: true) == expect(lid: false, off: false, hold: false, virtual: false))
        // Not kept awake: no stand-in, nothing switched off, and display sleep as normal, lid open or closed.
        precondition(plan(false, false, true) == expect(lid: false, off: false, hold: false, virtual: false))
        precondition(plan(true, false, true) == expect(lid: false, off: false, hold: false, virtual: true))
        precondition(plan(true, false, false) == expect(lid: false, off: false, hold: false, virtual: true))
        // Lid open without the menu's screen: nothing.
        precondition(plan(false, true, false) == expect(lid: false, off: false, hold: false, virtual: false))
        print("Display sleep policy passed")
    }
}
