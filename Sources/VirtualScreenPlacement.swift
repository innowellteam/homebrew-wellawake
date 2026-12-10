import CoreGraphics

enum DockSide: String {
    case left, right
}

// Return a new origin only when the virtual screen reaches the Dock's outer edge.
func virtualScreenOrigin(virtual: CGRect, physical: [CGRect], dock: DockSide) -> CGPoint? {
    guard let anchor = physical.max(by: { $0.maxY < $1.maxY }),
          let left = physical.map(\.minX).min(), let right = physical.map(\.maxX).max() else { return nil }
    switch dock {
    case .left where virtual.minX > left, .right where virtual.maxX < right:
        return nil
    default:
        break
    }
    // Attach below the lowest physical display, with at least one point of horizontal overlap.
    // A wide virtual display may extend beyond the opposite side, but never the Dock's side.
    let x: CGFloat
    switch dock {
    case .left:
        x = max(anchor.minX, left + 1)
    case .right:
        x = min(anchor.minX, right - virtual.width - 1)
    }
    return CGPoint(x: x, y: anchor.maxY)
}
