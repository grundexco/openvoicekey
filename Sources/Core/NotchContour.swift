import CoreGraphics

// NSScreen supplies the camera band, without its corner radii. Construct
// mirrored shoulders with horizontal tangents at the screen edge and bottom.
// The same coordinates drive the static view, moving mask and reflected edge.
enum NotchContour {
    static func path(_ rect: CGRect, topDown: Bool, pull: CGFloat = 0,
                     openEdge: Bool = false) -> CGPath {
        let scale = min(rect.height / 38, rect.width / 80)
        let tension = min(1, max(0, pull))
        let lip = (5.75 + 2.75 * tension) * scale
        let foot = (10.5 + 2.5 * tension) * scale
        let h = rect.height
        let w = rect.width
        func p(_ x: CGFloat, _ depth: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x, y: topDown ? rect.minY + depth : rect.maxY - depth)
        }
        let shape = CGMutablePath()
        shape.move(to: p(0, 0))
        shape.addCurve(to: p(lip, lip), control1: p(0.66 * lip, 0), control2: p(lip, 0.34 * lip))
        shape.addLine(to: p(lip, h - foot))
        shape.addCurve(to: p(lip + foot, h), control1: p(lip, h - 0.34 * foot),
                       control2: p(lip + 0.34 * foot, h))
        shape.addLine(to: p(w - lip - foot, h))
        shape.addCurve(to: p(w - lip, h - foot), control1: p(w - lip - 0.34 * foot, h),
                       control2: p(w - lip, h - 0.34 * foot))
        shape.addLine(to: p(w - lip, lip))
        shape.addCurve(to: p(w, 0), control1: p(w - lip, 0.34 * lip), control2: p(w - 0.66 * lip, 0))
        if !openEdge { shape.closeSubpath() }
        return shape
    }
}
