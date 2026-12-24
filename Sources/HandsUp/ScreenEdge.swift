import Foundation

/// The side of the screen the strip of heads sticks to.
enum ScreenEdge: String {
    case left, right, top, bottom

    var isHorizontal: Bool { self == .top || self == .bottom }

    /// The edge with the smallest gap to `frame`. Sides win over top and bottom when equal.
    static func nearest(to frame: NSRect, in area: NSRect) -> ScreenEdge {
        let gaps: [(ScreenEdge, CGFloat)] = [
            (.right, area.maxX - frame.maxX), (.left, frame.minX - area.minX),
            (.top, area.maxY - frame.maxY), (.bottom, frame.minY - area.minY),
        ]
        return gaps.min { $0.1 < $1.1 }!.0
    }

    /// `rect` moved against this edge, and kept inside `area`.
    func attach(_ rect: NSRect, in area: NSRect, gap: CGFloat = 0) -> NSRect {
        var result = rect
        switch self {
        case .left: result.origin.x = area.minX + gap
        case .right: result.origin.x = area.maxX - rect.width - gap
        case .top: result.origin.y = area.maxY - rect.height - gap
        case .bottom: result.origin.y = area.minY + gap
        }
        return result.kept(in: area)
    }
}

extension NSRect {
    func kept(in area: NSRect) -> NSRect {
        var result = self
        result.origin.x = max(min(minX, area.maxX - width), area.minX)
        result.origin.y = min(max(minY, area.minY), area.maxY - height)
        return result
    }
}
