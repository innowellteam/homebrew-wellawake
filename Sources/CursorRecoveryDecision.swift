import CoreGraphics
import Foundation

/// Decides whether a cursor on WellAwake's virtual screen should be returned to a real display.
enum CursorRecovery {
    static func destination(cursor: CGPoint, virtualBounds: CGRect?, realBounds: [CGRect], watchingVirtualScreen: Bool) -> CGPoint? {
        guard !watchingVirtualScreen, let virtualBounds, virtualBounds.contains(cursor),
              !realBounds.isEmpty, !realBounds.contains(where: { $0.contains(cursor) }) else { return nil }

        return realBounds.map { bounds -> (point: CGPoint, distance: CGFloat) in
            // Stay inside the display at its far edges; the exact max coordinate belongs to the
            // adjoining display when screens share an edge.
            let point = CGPoint(x: min(max(cursor.x, bounds.minX), bounds.maxX - 1),
                                y: min(max(cursor.y, bounds.minY), bounds.maxY - 1))
            let dx = point.x - cursor.x
            let dy = point.y - cursor.y
            return (point, dx * dx + dy * dy)
        }.min { $0.distance < $1.distance }?.point
    }
}
