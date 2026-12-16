import Foundation
import CoreGraphics

enum FolderFanEdge { case bottom, left, right }

/// One bounded fan page. The full item list stays with the presenter; an
/// overflow slot explicitly opens the complete existing browser.
struct FolderFanLayout {
    static let maximumSlots = 10
    let frame: CGRect
    let iconSize: CGFloat
    let labelWidth: CGFloat
    let labelsOnLeft: Bool
    let visibleItemCount: Int
    let hasMore: Bool
    let iconCenters: [CGPoint]
    let rotations: [CGFloat]
    let collapsedCenter: CGPoint
    var slotCount: Int { iconCenters.count }
    var backgroundZIndex: Double { -Double(slotCount) - 1 }
    func itemZIndex(at index: Int) -> Double { -Double(index) }
    var rowWidth: CGFloat { labelWidth + 8 + iconSize }

    init(anchor: CGRect, screen: CGRect, requestedIconSize: CGFloat, itemCount: Int, edge: FolderFanEdge) {
        let size = min(requestedIconSize, screen.width / 5, screen.height / 4)
        let padding = max(12, size * 0.25)
        let sweep = min(size * 1.4, screen.width * 0.1)
        iconSize = size
        labelWidth = min(140, max(0, screen.width - size - 8 - sweep - padding * 2))
        labelsOnLeft = edge == .right || (edge == .bottom && anchor.midX - screen.minX > labelWidth + size)
        let spacing = size * 1.05 + 4
        let up = screen.maxY - anchor.midY >= anchor.midY - screen.minY
        let verticalSign: CGFloat = edge == .bottom || up ? 1 : -1
        let base = CGPoint(x: edge == .left ? anchor.maxX + 8 + size / 2 : edge == .right ? anchor.minX - 8 - size / 2 : anchor.midX,
                           y: edge == .bottom ? anchor.maxY + 8 + size / 2 : anchor.midY)
        let available = verticalSign > 0 ? screen.maxY - base.y : base.y - screen.minY
        let capacity = min(Self.maximumSlots, max(1, Int(floor((available - size / 2 - padding) / spacing)) + 1))
        hasMore = itemCount > capacity
        visibleItemCount = hasMore ? max(0, capacity - 1) : itemCount
        let count = max(1, visibleItemCount + (hasMore ? 1 : 0))
        let sweepSign: CGFloat = edge == .left ? 1 : edge == .right ? -1 : screen.maxX - base.x > sweep + size ? 1 : -1
        var points: [CGPoint] = []
        var angles: [CGFloat] = []
        var bounds = CGRect.null
        let width = labelWidth + 8 + size
        for index in 0..<count {
            let t = CGFloat(index) / CGFloat(max(1, count - 1))
            let point = CGPoint(x: base.x + sweepSign * sweep * t * t, y: base.y + verticalSign * spacing * CGFloat(index))
            points.append(point)
            angles.append(sweepSign * verticalSign * 18 * t)
            let left = labelsOnLeft ? point.x - size / 2 - labelWidth - 8 : point.x - size / 2
            bounds = bounds.union(CGRect(x: left, y: point.y - size / 2, width: width, height: size))
        }
        bounds = bounds.insetBy(dx: -padding, dy: -padding)
        let x = min(max(bounds.minX, screen.minX), screen.maxX - bounds.width)
        let y = min(max(bounds.minY, screen.minY), screen.maxY - bounds.height)
        frame = CGRect(x: x, y: y, width: bounds.width, height: bounds.height)
        iconCenters = points.map { CGPoint(x: $0.x - bounds.minX, y: bounds.maxY - $0.y) }
        rotations = angles
        collapsedCenter = CGPoint(x: anchor.midX - frame.minX, y: frame.maxY - anchor.midY)
    }

    func rowFrame(at index: Int) -> CGRect {
        let center = iconCenters[index]
        let x = labelsOnLeft ? center.x - iconSize / 2 - labelWidth - 8 : center.x - iconSize / 2
        return CGRect(x: x, y: center.y - iconSize / 2, width: rowWidth, height: iconSize)
    }
}
