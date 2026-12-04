import AppKit
import CoreGraphics
import Foundation

private extension Notification.Name {
    static let wellAwakeDisplayConfigurationChanged = Notification.Name("WellAwakeDisplayConfigurationChanged")
}

// Core Graphics calls this before and after every display change. Defer to the main queue so the
// check reads the completed display configuration and doesn't do work inside the callback.
private let cursorDisplayReconfigurationCallback: CGDisplayReconfigurationCallBack = { _, _, _ in
    DispatchQueue.main.async {
        NotificationCenter.default.post(name: .wellAwakeDisplayConfigurationChanged, object: nil)
    }
}

@MainActor
final class CursorGuard {
    private let isWatchingVirtualScreen: () -> Bool
    private var mouseMonitor: Any?
    private var displayObserver: NSObjectProtocol?

    init(isWatchingVirtualScreen: @escaping () -> Bool) {
        self.isWatchingVirtualScreen = isWatchingVirtualScreen
    }

    func start() {
        guard mouseMonitor == nil else { return }
        mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]) { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.check() } }
        }
        displayObserver = NotificationCenter.default.addObserver(forName: .wellAwakeDisplayConfigurationChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        CGDisplayRegisterReconfigurationCallback(cursorDisplayReconfigurationCallback, nil)
        check()
    }

    func check() {
        guard let virtualDisplay = virtualScreenDisplay(),
              let cursor = CGEvent(source: nil)?.location else { return }

        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return }
        var displayIDs = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &displayIDs, &count) == .success else { return }
        let realBounds = displayIDs.prefix(Int(count))
            .filter { CGDisplayVendorNumber($0) != wellAwakeDisplayVendor }
            .map(CGDisplayBounds)
        let destination = CursorRecovery.destination(cursor: cursor,
                                                     virtualBounds: CGDisplayBounds(virtualDisplay),
                                                     realBounds: realBounds,
                                                     watchingVirtualScreen: isWatchingVirtualScreen())
        if let destination { CGWarpMouseCursorPosition(destination) }
    }
}
