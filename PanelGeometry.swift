import Foundation
import CoreGraphics

enum PanelGeometry {
    static let width: CGFloat = 306
    static let rowHeight: CGFloat = 33
    static let top: CGFloat = 8
    static let bottom: CGFloat = 32
    static let compactRows = 3
    static let maxRows = 9

    // The status item handles its own primary click. A second dismissal for
    // that same press would hide the panel before its toggle action runs.
    static func shouldDismiss(at point:CGPoint, primary:Bool, button:CGRect?) -> Bool {
        !(primary && button?.contains(point) == true)
    }

    /// AppKit coordinates. The top edge is invariant when rows expand downwards.
    static func frame(in visible: CGRect, button: CGRect?, detached: CGRect? = nil,
                      height: CGFloat) -> CGRect {
        let area = visible.insetBy(dx: 6, dy: 5)
        let w = min(width, area.width)
        let h = min(height, area.height)
        let anchorX = button?.midX ?? visible.midX
        let left = detached?.minX ?? (anchorX - w / 2)
        let top = detached?.maxY ?? min(area.maxY, (button?.minY ?? visible.maxY) - 5)
        return CGRect(x: min(max(left.rounded(), area.minX), area.maxX - w),
                      y: min(max(top.rounded() - h, area.minY), area.maxY - h),
                      width: w, height: h)
    }
}
