import CoreGraphics

private let virtual = CGRect(x: 1000, y: 0, width: 1920, height: 1080)
private let real = CGRect(x: 0, y: 0, width: 1000, height: 800)

func expect(_ expected: CGPoint?, _ actual: CGPoint?, _ message: String) {
    precondition(expected == actual, "\(message): expected \(String(describing: expected)), got \(String(describing: actual))")
}

@main
struct CursorRecoveryTests {
    static func main() {
        expect(nil, CursorRecovery.destination(cursor: CGPoint(x: 1200, y: 200), virtualBounds: virtual, realBounds: [], watchingVirtualScreen: false),
               "no real display leaves the cursor alone")
        expect(nil, CursorRecovery.destination(cursor: CGPoint(x: 1200, y: 200), virtualBounds: virtual, realBounds: [real], watchingVirtualScreen: true),
               "watching allows the cursor on the virtual screen")
        expect(nil, CursorRecovery.destination(cursor: CGPoint(x: 200, y: 200), virtualBounds: virtual, realBounds: [real], watchingVirtualScreen: false),
               "cursor on a real display stays there")
        expect(CGPoint(x: 999, y: 200), CursorRecovery.destination(cursor: CGPoint(x: 1200, y: 200), virtualBounds: virtual, realBounds: [real], watchingVirtualScreen: false),
               "virtual-screen cursor returns to the nearest point on the real display")
        expect(CGPoint(x: 899, y: 400), CursorRecovery.destination(cursor: CGPoint(x: 1200, y: 400), virtualBounds: virtual,
                                                                   realBounds: [CGRect(x: 0, y: 0, width: 900, height: 800), CGRect(x: 1800, y: 0, width: 900, height: 800)],
                                                                   watchingVirtualScreen: false),
               "nearest real display is selected")
        print("cursor recovery decision tests passed")
    }
}
