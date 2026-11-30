import AppKit
import ApplicationServices

// The window number of an Accessibility window: an unpublished call that window managers use, looked up
// at run time so a macOS without it falls back to matching frames.
private typealias AXUIElementGetWindow = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
private let axUIElementGetWindow: AXUIElementGetWindow? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_AXUIElementGetWindow")
    .map { unsafeBitCast($0, to: AXUIElementGetWindow.self) }

struct WindowIdentity: Hashable {
    let processID: pid_t
    let windowNumber: CGWindowID
}

/// Moves standard app windows off WellAwake's menu virtual screen.
@MainActor
final class WindowRecovery {
    var onNeedsPermission: () -> Void = {}
    private var showedPermissionInstructions = false

    func windowsOnVirtualScreen() -> Set<WindowIdentity> {
        guard let virtualBounds = virtualScreenBounds() else { return [] }
        return Set(windowList().compactMap { info in
            guard let identity = identity(from: info), let bounds = bounds(from: info), isOnVirtualScreen(bounds, virtualBounds) else { return nil }
            return identity
        })
    }

    func bringAllWindowsBack() {
        moveWindows(excluding: [])
    }

    // To `display`, or a real screen if nil.
    func bringNewWindowsBack(excluding existing: Set<WindowIdentity>, to display: CGDirectDisplayID? = nil) {
        moveWindows(excluding: existing, to: display)
    }

    // Where each window on the virtual screen is, measured from the screen's top left, and its size.
    func windowFramesOnVirtualScreen() -> [WindowIdentity: CGRect] {
        guard let virtualBounds = virtualScreenBounds() else { return [:] }
        var frames: [WindowIdentity: CGRect] = [:]
        for info in windowList() {
            guard let identity = identity(from: info), let bounds = bounds(from: info), isOnVirtualScreen(bounds, virtualBounds) else { continue }
            frames[identity] = bounds.offsetBy(dx: -virtualBounds.minX, dy: -virtualBounds.minY)
        }
        return frames
    }

    // Those of `windows` still open but not on the virtual screen.
    func notOnVirtualScreen(_ windows: Set<WindowIdentity>) -> Set<WindowIdentity> {
        let open = Set(windowList().compactMap(identity(from:)))
        return windows.intersection(open).subtracting(windowsOnVirtualScreen())
    }

    // Puts windows back where they were on the virtual screen, at the size they were, after macOS moved
    // them off it and shrank them to fit. Asks for nothing, as no one may be there to answer: false
    // without Accessibility permission.
    func returnToVirtualScreen(_ frames: [WindowIdentity: CGRect]) -> Bool {
        guard accessibilityProcessIsTrusted() else { return false }
        guard !frames.isEmpty, let virtualBounds = virtualScreenBounds() else { return true }
        let listedWindows = windowList()
        let processIDs = Set(frames.keys.map(\.processID))
        for app in NSWorkspace.shared.runningApplications where processIDs.contains(app.processIdentifier) {
            let application = AXUIElementCreateApplication(app.processIdentifier)
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(application, kAXWindowsAttribute as CFString, &value) == .success,
                  let windows = value as? [AXUIElement] else { continue }
            for window in windows where isStandardWindow(window) {
                guard let position = windowPosition(window), let size = windowSize(window),
                      let identity = windowIdentity(window, position: position, size: size, in: listedWindows),
                      let frame = frames[identity]?.offsetBy(dx: virtualBounds.minX, dy: virtualBounds.minY) else { continue }
                // Moved before it's resized, so it fits.
                var point = frame.origin, newSize = frame.size
                if point != position, let axPosition = AXValueCreate(.cgPoint, &point) {
                    let error = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, axPosition)
                    if error != .success {
                        NSLog("WellAwake: couldn't move window at %@ back to the virtual screen (AX error \(error.rawValue))", NSStringFromPoint(position))
                    }
                }
                if newSize != size, let axSize = AXValueCreate(.cgSize, &newSize) {
                    let error = AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, axSize)
                    if error != .success {
                        NSLog("WellAwake: couldn't resize window at %@ on the virtual screen (AX error \(error.rawValue))", NSStringFromPoint(point))
                    }
                }
            }
        }
        return true
    }

    private func moveWindows(excluding existing: Set<WindowIdentity>, to display: CGDirectDisplayID? = nil) {
        guard let virtualBounds = virtualScreenBounds(), let destination = display.map(CGDisplayBounds) ?? realScreenBounds() else { return }
        guard hasAccessibilityPermission() else { return }
        let listedWindows = windowList()
        for app in NSWorkspace.shared.runningApplications where app.processIdentifier != getpid() {
            let application = AXUIElementCreateApplication(app.processIdentifier)
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(application, kAXWindowsAttribute as CFString, &value) == .success,
                  let windows = value as? [AXUIElement] else { continue }
            for window in windows where isStandardWindow(window) {
                guard let position = windowPosition(window), let size = windowSize(window),
                      isOnVirtualScreen(CGRect(origin: position, size: size), virtualBounds) else { continue }
                if !existing.isEmpty {
                    guard let identity = windowIdentity(window, position: position, size: size, in: listedWindows),
                          !existing.contains(identity) else { continue }
                }
                let x = min(max(destination.midX - size.width / 2, destination.minX), max(destination.minX, destination.maxX - size.width))
                let y = min(max(destination.midY - size.height / 2, destination.minY), max(destination.minY, destination.maxY - size.height))
                var point = CGPoint(x: x, y: y)
                guard let axPosition = AXValueCreate(.cgPoint, &point) else { continue }
                let error = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, axPosition)
                if error != .success {
                    NSLog("WellAwake: couldn't move window at %@ from the virtual screen (AX error \(error.rawValue))", NSStringFromPoint(position))
                }
            }
        }
    }

    private func hasAccessibilityPermission() -> Bool {
        guard !accessibilityProcessIsTrusted() else { return true }
        if !showedPermissionInstructions {
            showedPermissionInstructions = true
            onNeedsPermission()
        }
        return false
    }

    private func isStandardWindow(_ window: AXUIElement) -> Bool {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXSubroleAttribute as CFString, &value) == .success,
              let subrole = value as? String else { return false }
        return subrole == kAXStandardWindowSubrole as String
    }

    private func windowIdentity(_ window: AXUIElement, position: CGPoint, size: CGSize, in listedWindows: [[String: Any]]) -> WindowIdentity? {
        var processID: pid_t = 0
        guard AXUIElementGetPid(window, &processID) == .success,
              processID != getpid() else { return nil }
        // Frames can disagree for a few seconds after the screens change, while macOS moves and resizes windows.
        var windowNumber: CGWindowID = 0
        if let axUIElementGetWindow, axUIElementGetWindow(window, &windowNumber) == .success {
            return WindowIdentity(processID: processID, windowNumber: windowNumber)
        }
        let frame = CGRect(origin: position, size: size)
        let matches = listedWindows.compactMap { info -> WindowIdentity? in
            guard let identity = identity(from: info), identity.processID == processID,
                  let bounds = bounds(from: info),
                  abs(bounds.origin.x - frame.origin.x) <= 2, abs(bounds.origin.y - frame.origin.y) <= 2,
                  abs(bounds.width - frame.width) <= 2, abs(bounds.height - frame.height) <= 2 else { return nil }
            return identity
        }
        // If identical frames make the Accessibility element ambiguous, leave it alone during
        // automatic recovery. Manual recovery doesn't use this mapping.
        guard matches.count == 1 else { return nil }
        return matches[0]
    }

    private func windowPosition(_ window: AXUIElement) -> CGPoint? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        return AXValueGetValue(value as! AXValue, .cgPoint, &point) ? point : nil
    }

    private func windowSize(_ window: AXUIElement) -> CGSize? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var size = CGSize.zero
        return AXValueGetValue(value as! AXValue, .cgSize, &size) ? size : nil
    }

    private func virtualScreenBounds() -> CGRect? {
        guard let display = virtualScreenDisplay() else { return nil }
        return CGDisplayBounds(display)
    }

    private func realScreenBounds() -> CGRect? {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return nil }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &displays, &count) == .success else { return nil }
        let realDisplays = displays.prefix(Int(count)).filter { CGDisplayVendorNumber($0) != wellAwakeDisplayVendor }
        guard let display = realDisplays.first(where: { $0 == CGMainDisplayID() }) ?? realDisplays.first else { return nil }
        return CGDisplayBounds(display)
    }

    private func windowList() -> [[String: Any]] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [] }
        return list.filter { ($0[kCGWindowLayer as String] as? Int) == 0 && ($0[kCGWindowOwnerPID as String] as? pid_t) != getpid() }
    }

    private func identity(from info: [String: Any]) -> WindowIdentity? {
        guard let processID = info[kCGWindowOwnerPID as String] as? pid_t,
              let number = info[kCGWindowNumber as String] as? NSNumber else { return nil }
        return WindowIdentity(processID: processID, windowNumber: number.uint32Value)
    }

    private func bounds(from info: [String: Any]) -> CGRect? {
        guard let description = info[kCGWindowBounds as String] as? NSDictionary else { return nil }
        var rect = CGRect.zero
        return CGRectMakeWithDictionaryRepresentation(description as CFDictionary, &rect) ? rect : nil
    }

    private func isOnVirtualScreen(_ window: CGRect, _ virtualScreen: CGRect) -> Bool {
        virtualScreen.contains(CGPoint(x: window.midX, y: window.midY))
    }
}
