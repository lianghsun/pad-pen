import AppKit

// MARK: - Stroke model

struct InkPoint { var x: CGFloat; var y: CGFloat; var p: CGFloat }

final class Stroke {
    let id: Int32
    let color: NSColor
    let width: CGFloat        // fraction of screen width
    var points: [InkPoint] = []
    var isHighlighter: Bool { color.alphaComponent < 0.9 }
    init(id: Int32, color: NSColor, width: CGFloat) { self.id = id; self.color = color; self.width = width }
}

// MARK: - Overlay

final class OverlayView: NSView {
    var strokes: [Stroke] = []
    var hover: CGPoint? = nil   // normalized
    override var isFlipped: Bool { true }

    func px(_ p: InkPoint) -> CGPoint { CGPoint(x: p.x * bounds.width, y: p.y * bounds.height) }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.clear(dirtyRect)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        for s in strokes where !s.points.isEmpty {
            let base = s.width * bounds.width
            ctx.setStrokeColor(s.color.cgColor)
            if s.isHighlighter || s.points.count == 1 {
                ctx.setLineWidth(base)
                ctx.beginPath()
                ctx.move(to: px(s.points[0]))
                if s.points.count == 1 { ctx.addLine(to: px(s.points[0])) }
                for p in s.points.dropFirst() { ctx.addLine(to: px(p)) }
                ctx.strokePath()
            } else {
                for i in 1..<s.points.count {
                    let a = s.points[i - 1], b = s.points[i]
                    ctx.setLineWidth(base * (0.35 + 0.65 * (a.p + b.p) / 2))
                    ctx.beginPath(); ctx.move(to: px(a)); ctx.addLine(to: px(b)); ctx.strokePath()
                }
            }
        }
        if let h = hover {
            let c = CGPoint(x: h.x * bounds.width, y: h.y * bounds.height)
            let r: CGFloat = 9
            ctx.setFillColor(NSColor.systemRed.withAlphaComponent(0.85).cgColor)
            ctx.fillEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.9).cgColor)
            ctx.setLineWidth(2)
            ctx.strokeEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
        }
    }

    func dirty(around pts: [InkPoint], width: CGFloat) {
        guard let f = pts.first else { return }
        var r = CGRect(origin: px(f), size: .zero)
        for p in pts.dropFirst() { r = r.union(CGRect(origin: px(p), size: .zero)) }
        let pad = width * bounds.width + 4
        setNeedsDisplay(r.insetBy(dx: -pad, dy: -pad))
    }
}

