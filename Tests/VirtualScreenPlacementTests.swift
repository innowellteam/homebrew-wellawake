import CoreGraphics

@main
struct VirtualScreenPlacementTests {
    static func main() {
        let physical = [CGRect(x: -1000, y: 0, width: 1000, height: 800),
                        CGRect(x: 0, y: 200, width: 1200, height: 900)]
        let virtual = CGRect(x: 1200, y: 0, width: 1920, height: 1080)
        precondition(virtualScreenOrigin(virtual: virtual, physical: physical, dock: .right) == CGPoint(x: -721, y: 1100))
        let leftVirtual = CGRect(x: -2920, y: 0, width: 1920, height: 1080)
        precondition(virtualScreenOrigin(virtual: leftVirtual, physical: physical, dock: .left) == CGPoint(x: 0, y: 1100))
        precondition(virtualScreenOrigin(virtual: virtual, physical: physical, dock: .left) == nil)
        precondition(virtualScreenOrigin(virtual: virtual, physical: [], dock: .right) == nil)
        // Equal outer edges are unsafe, including when the physical display is narrower.
        let narrow = [CGRect(x: 0, y: 0, width: 800, height: 600)]
        precondition(virtualScreenOrigin(virtual: CGRect(x: -1120, y: 600, width: 1920, height: 1080), physical: narrow, dock: .right) == CGPoint(x: -1121, y: 600))
        precondition(virtualScreenOrigin(virtual: CGRect(x: 0, y: 600, width: 1920, height: 1080), physical: narrow, dock: .left) == CGPoint(x: 1, y: 600))
        print("virtual screen placement tests passed")
    }
}
