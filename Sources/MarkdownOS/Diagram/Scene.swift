import AppKit

/// A finished diagram: plain drawing primitives in a y-down coordinate space.
/// Every diagram type (Mermaid, C4) builds one of these from the theme, and one
/// renderer draws it into any CGContext (screen, PDF, PNG, terminal image).
struct Scene {
    var size: CGSize
    var items: [SceneItem] = []
    /// Background used for exported images. The live view draws the document background.
    var background: NSColor

    init(size: CGSize = .zero, background: NSColor) {
        self.size = size
        self.background = background
    }

    mutating func add(_ item: SceneItem) { items.append(item) }
}

enum ShapeKind: Equatable {
    case rect
    case roundedRect(CGFloat)
    case stadium            // pill
    case circle
    case doubleCircle
    case ellipse
    case diamond
    case hexagon
    case cylinder           // database
    case queue              // horizontal cylinder
    case person             // head + rounded body (C4)
    case parallelogram
    case parallelogramAlt
    case trapezoid
    case trapezoidAlt
    case subroutine         // rect with inner vertical lines
    case flag               // asymmetric ">" shape
    case filledCircle       // state start
    case bullseye           // state end
    case bar                // fork/join
}

enum Marker: Equatable {
    case none
    case arrow              // filled triangle
    case openArrow          // two-line chevron
    case triangleOpen       // hollow triangle (inheritance / realization)
    case diamondFilled      // composition
    case diamondOpen        // aggregation
    case circle             // flowchart --o
    case cross              // flowchart --x
    // ER crow's foot
    case erOne              // ||
    case erZeroOrOne        // o|
    case erMany             // }| one or more
    case erZeroOrMany       // }o
}

struct StrokeStyle {
    var color: NSColor
    var width: CGFloat = 1.2
    var dash: [CGFloat] = []

    static func dashed(_ color: NSColor, _ width: CGFloat = 1.2) -> StrokeStyle {
        StrokeStyle(color: color, width: width, dash: [5, 4])
    }
}

enum SceneItem {
    /// A filled and/or stroked shape.
    case shape(ShapeKind, rect: CGRect, fill: NSColor?, stroke: StrokeStyle?, shadow: Bool)
    /// A polyline or smooth curve through points, with optional end markers.
    case line(points: [CGPoint], curved: Bool, stroke: StrokeStyle, start: Marker, end: Marker)
    /// Text drawn inside a rect (wraps to its width), optionally on a rounded background.
    case text(NSAttributedString, rect: CGRect, background: NSColor?)
    /// A raw path (separators inside class boxes, lifelines, frames).
    case path(CGPath, fill: NSColor?, stroke: StrokeStyle?)
}

// MARK: - Text helpers

enum SceneText {
    static func paragraph(_ alignment: NSTextAlignment, lineSpacing: CGFloat = 1) -> NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.alignment = alignment
        p.lineBreakMode = .byWordWrapping
        p.lineSpacing = lineSpacing
        return p
    }

    static func string(_ text: String, _ font: NSFont, _ color: NSColor, align: NSTextAlignment = .center) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [
            .font: font, .foregroundColor: color, .paragraphStyle: paragraph(align),
        ])
    }

    /// Size of attributed text wrapped at maxWidth.
    static func measure(_ s: NSAttributedString, maxWidth: CGFloat = 10_000) -> CGSize {
        guard s.length > 0 else { return .zero }
        let r = s.boundingRect(with: CGSize(width: maxWidth, height: 100_000),
                               options: [.usesLineFragmentOrigin, .usesFontLeading])
        return CGSize(width: ceil(r.width), height: ceil(r.height))
    }
}

// MARK: - Renderer

enum SceneRenderer {
    /// Draws the scene into a y-down context whose origin is the scene's top-left.
    static func draw(_ scene: Scene, in ctx: CGContext) {
        for item in scene.items {
            switch item {
            case let .shape(kind, rect, fill, stroke, shadow):
                drawShape(kind, rect, fill, stroke, shadow, ctx)
            case let .line(points, curved, stroke, start, end):
                drawLine(points, curved, stroke, start, end, ctx)
            case let .text(string, rect, background):
                drawText(string, rect, background, ctx)
            case let .path(path, fill, stroke):
                ctx.saveGState()
                if let fill {
                    ctx.addPath(path)
                    ctx.setFillColor(fill.cgColor)
                    ctx.fillPath()
                }
                if let stroke {
                    ctx.addPath(path)
                    apply(stroke, ctx)
                    ctx.strokePath()
                }
                ctx.restoreGState()
            }
        }
    }

    // MARK: Shapes

    static func shapePath(_ kind: ShapeKind, _ r: CGRect) -> CGPath {
        let p = CGMutablePath()
        switch kind {
        case .rect:
            p.addRect(r)
        case .roundedRect(let radius):
            let rr = min(radius, r.width / 2, r.height / 2)
            p.addRoundedRect(in: r, cornerWidth: rr, cornerHeight: rr)
        case .stadium:
            let rr = r.height / 2
            p.addRoundedRect(in: r, cornerWidth: min(rr, r.width / 2), cornerHeight: rr)
        case .circle, .filledCircle:
            let d = min(r.width, r.height)
            p.addEllipse(in: CGRect(x: r.midX - d / 2, y: r.midY - d / 2, width: d, height: d))
        case .doubleCircle, .bullseye:
            let d = min(r.width, r.height)
            p.addEllipse(in: CGRect(x: r.midX - d / 2, y: r.midY - d / 2, width: d, height: d))
        case .ellipse:
            p.addEllipse(in: r)
        case .diamond:
            p.move(to: CGPoint(x: r.midX, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.midY))
            p.addLine(to: CGPoint(x: r.midX, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX, y: r.midY))
            p.closeSubpath()
        case .hexagon:
            let inset = min(r.height / 2, r.width / 4)
            p.move(to: CGPoint(x: r.minX + inset, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX - inset, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.midY))
            p.addLine(to: CGPoint(x: r.maxX - inset, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX + inset, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX, y: r.midY))
            p.closeSubpath()
        case .cylinder:
            let ry = min(9, r.height / 6)
            p.move(to: CGPoint(x: r.minX, y: r.minY + ry))
            p.addCurve(to: CGPoint(x: r.maxX, y: r.minY + ry),
                       control1: CGPoint(x: r.minX, y: r.minY - ry / 3),
                       control2: CGPoint(x: r.maxX, y: r.minY - ry / 3))
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - ry))
            p.addCurve(to: CGPoint(x: r.minX, y: r.maxY - ry),
                       control1: CGPoint(x: r.maxX, y: r.maxY + ry / 3),
                       control2: CGPoint(x: r.minX, y: r.maxY + ry / 3))
            p.closeSubpath()
        case .queue:
            let rx = min(12, r.width / 6)
            p.move(to: CGPoint(x: r.minX + rx, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX - rx, y: r.minY))
            p.addCurve(to: CGPoint(x: r.maxX - rx, y: r.maxY),
                       control1: CGPoint(x: r.maxX + rx / 3, y: r.minY),
                       control2: CGPoint(x: r.maxX + rx / 3, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX + rx, y: r.maxY))
            p.addCurve(to: CGPoint(x: r.minX + rx, y: r.minY),
                       control1: CGPoint(x: r.minX - rx / 3, y: r.maxY),
                       control2: CGPoint(x: r.minX - rx / 3, y: r.minY))
            p.closeSubpath()
        case .person:
            let head: CGFloat = min(19, r.width / 5)
            let body = CGRect(x: r.minX, y: r.minY + head * 1.5, width: r.width, height: r.height - head * 1.5)
            p.addRoundedRect(in: body, cornerWidth: 16, cornerHeight: 16)
            p.addEllipse(in: CGRect(x: r.midX - head, y: r.minY, width: head * 2, height: head * 2))
        case .parallelogram, .parallelogramAlt:
            let k = min(r.height * 0.4, r.width / 5)
            let flip = kind == .parallelogramAlt
            p.move(to: CGPoint(x: r.minX + (flip ? 0 : k), y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX - (flip ? k : 0), y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX - (flip ? 0 : k), y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX + (flip ? k : 0), y: r.maxY))
            p.closeSubpath()
        case .trapezoid, .trapezoidAlt:
            let k = min(r.height * 0.4, r.width / 5)
            let up = kind == .trapezoid
            p.move(to: CGPoint(x: r.minX + (up ? k : 0), y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX - (up ? k : 0), y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX - (up ? 0 : k), y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX + (up ? 0 : k), y: r.maxY))
            p.closeSubpath()
        case .subroutine:
            p.addRoundedRect(in: r, cornerWidth: 3, cornerHeight: 3)
        case .flag:
            let k = min(r.height / 2, r.width / 6)
            p.move(to: CGPoint(x: r.minX, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX + k, y: r.midY))
            p.closeSubpath()
        case .bar:
            p.addRoundedRect(in: r, cornerWidth: min(3, r.height / 2), cornerHeight: min(3, r.height / 2))
        }
        return p
    }

    private static func drawShape(_ kind: ShapeKind, _ r: CGRect, _ fill: NSColor?, _ stroke: StrokeStyle?, _ shadow: Bool, _ ctx: CGContext) {
        let path = shapePath(kind, r)
        ctx.saveGState()
        if let fill {
            if shadow {
                ctx.setShadow(offset: CGSize(width: 0, height: 1.5), blur: 5,
                              color: NSColor.black.withAlphaComponent(0.12).cgColor)
            }
            ctx.addPath(path)
            ctx.setFillColor(fill.cgColor)
            ctx.fillPath()
            ctx.setShadow(offset: .zero, blur: 0, color: nil)
        }
        if let stroke {
            ctx.addPath(path)
            apply(stroke, ctx)
            ctx.strokePath()
            // Inner details.
            let detail = CGMutablePath()
            switch kind {
            case .cylinder:
                let ry = min(9, r.height / 6)
                detail.move(to: CGPoint(x: r.minX, y: r.minY + ry))
                detail.addCurve(to: CGPoint(x: r.maxX, y: r.minY + ry),
                                control1: CGPoint(x: r.minX, y: r.minY + ry * 2.33),
                                control2: CGPoint(x: r.maxX, y: r.minY + ry * 2.33))
            case .queue:
                let rx = min(12, r.width / 6)
                detail.move(to: CGPoint(x: r.maxX - rx, y: r.minY))
                detail.addCurve(to: CGPoint(x: r.maxX - rx, y: r.maxY),
                                control1: CGPoint(x: r.maxX - rx * 2.33, y: r.minY),
                                control2: CGPoint(x: r.maxX - rx * 2.33, y: r.maxY))
            case .subroutine:
                detail.move(to: CGPoint(x: r.minX + 8, y: r.minY))
                detail.addLine(to: CGPoint(x: r.minX + 8, y: r.maxY))
                detail.move(to: CGPoint(x: r.maxX - 8, y: r.minY))
                detail.addLine(to: CGPoint(x: r.maxX - 8, y: r.maxY))
            case .doubleCircle:
                let d = min(r.width, r.height) - 8
                detail.addEllipse(in: CGRect(x: r.midX - d / 2, y: r.midY - d / 2, width: d, height: d))
            default:
                break
            }
            if !detail.isEmpty {
                ctx.addPath(detail)
                ctx.strokePath()
            }
        }
        if kind == .bullseye {
            let d = min(r.width, r.height) * 0.55
            ctx.addEllipse(in: CGRect(x: r.midX - d / 2, y: r.midY - d / 2, width: d, height: d))
            ctx.setFillColor((stroke?.color ?? fill ?? .labelColor).cgColor)
            ctx.fillPath()
        }
        ctx.restoreGState()
    }

    private static func apply(_ s: StrokeStyle, _ ctx: CGContext) {
        ctx.setStrokeColor(s.color.cgColor)
        ctx.setLineWidth(s.width)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.setLineDash(phase: 0, lengths: s.dash)
    }

    // MARK: Lines

    enum CurveSegment {
        case line(CGPoint)
        case cubic(CGPoint, CGPoint, CGPoint)
    }

    /// Drops repeated and nearly collinear interior points so routes do not wobble.
    static func simplify(_ pts: [CGPoint]) -> [CGPoint] {
        var out: [CGPoint] = []
        for p in pts where out.last.map({ hypot($0.x - p.x, $0.y - p.y) > 0.5 }) ?? true { out.append(p) }
        guard out.count > 2 else { return out }
        var kept = [out[0]]
        for i in 1..<(out.count - 1) {
            let a = kept[kept.count - 1], b = out[i], c = out[i + 1]
            let cross = (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x)
            let len = max(hypot(b.x - a.x, b.y - a.y) * hypot(c.x - b.x, c.y - b.y), 0.001)
            if abs(cross) / len > 0.07 { kept.append(b) }
        }
        kept.append(out[out.count - 1])
        return kept
    }

    /// A uniform B-spline through the route (the same smoothing as d3's curveBasis):
    /// it starts and ends on the first and last point and bends smoothly in between
    /// without kinking at every routing point.
    static func curveSegments(_ raw: [CGPoint], curved: Bool) -> (CGPoint, [CurveSegment]) {
        let pts = curved ? simplify(raw) : raw
        guard let first = pts.first else { return (.zero, []) }
        if !curved || pts.count < 3 { return (first, pts.dropFirst().map { .line($0) }) }
        if let smooth = singleCurve(pts) { return (first, smooth) }
        var segs: [CurveSegment] = []
        var p0 = pts[0], p1 = pts[1]
        segs.append(.line(CGPoint(x: (5 * p0.x + p1.x) / 6, y: (5 * p0.y + p1.y) / 6)))
        for p in pts.dropFirst(2) {
            segs.append(.cubic(CGPoint(x: (2 * p0.x + p1.x) / 3, y: (2 * p0.y + p1.y) / 3),
                               CGPoint(x: (p0.x + 2 * p1.x) / 3, y: (p0.y + 2 * p1.y) / 3),
                               CGPoint(x: (p0.x + 4 * p1.x + p.x) / 6, y: (p0.y + 4 * p1.y + p.y) / 6)))
            p0 = p1
            p1 = p
        }
        segs.append(.cubic(CGPoint(x: (2 * p0.x + p1.x) / 3, y: (2 * p0.y + p1.y) / 3),
                           CGPoint(x: (p0.x + 2 * p1.x) / 3, y: (p0.y + 2 * p1.y) / 3),
                           CGPoint(x: (p0.x + 5 * p1.x) / 6, y: (p0.y + 5 * p1.y) / 6)))
        segs.append(.line(p1))
        return (first, segs)
    }

    /// One cubic from the first to the last point, leaving and entering along the route's
    /// end directions (which are square to the box sides). Used when the route's interior
    /// points stay close to that curve, so routing detours that dodge nodes are kept but
    /// label offsets and end squaring no longer make the line wobble.
    private static func singleCurve(_ pts: [CGPoint]) -> [CurveSegment]? {
        let a = pts[0], b = pts[pts.count - 1]
        let span = hypot(b.x - a.x, b.y - a.y)
        guard span > 1 else { return nil }
        // Leave and enter straight out of a box side: snap each end direction to its axis.
        func axis(_ from: CGPoint, _ to: CGPoint) -> CGVector {
            let dx = to.x - from.x, dy = to.y - from.y
            return abs(dx) >= abs(dy) ? CGVector(dx: dx >= 0 ? 1 : -1, dy: 0) : CGVector(dx: 0, dy: dy >= 0 ? 1 : -1)
        }
        let t0 = axis(a, pts[1])
        let t1 = axis(pts[pts.count - 2], b)
        // Arm length follows the distance along each end's axis, so short hops stay tight
        // and long runs bend gently, with no overshoot.
        func reach(_ t: CGVector) -> CGFloat {
            max(14, abs((b.x - a.x) * t.dx + (b.y - a.y) * t.dy) * 0.55)
        }
        let c1 = CGPoint(x: a.x + t0.dx * reach(t0), y: a.y + t0.dy * reach(t0))
        let c2 = CGPoint(x: b.x - t1.dx * reach(t1), y: b.y - t1.dy * reach(t1))
        // Check the detour: every interior routing point must lie near the curve.
        var samples: [CGPoint] = []
        for k in 0...32 {
            let t = CGFloat(k) / 32, u = 1 - t
            samples.append(CGPoint(x: u * u * u * a.x + 3 * u * u * t * c1.x + 3 * u * t * t * c2.x + t * t * t * b.x,
                                   y: u * u * u * a.y + 3 * u * u * t * c1.y + 3 * u * t * t * c2.y + t * t * t * b.y))
        }
        let tolerance: CGFloat = 46
        var worst: (CGPoint, CGFloat)?
        for p in pts.dropFirst().dropLast() {
            let d = samples.map { hypot($0.x - p.x, $0.y - p.y) }.min() ?? 0
            if d > tolerance { return nil }
            if d > (worst?.1 ?? 8) { worst = (p, d) }
        }
        // A clear middle point (where the label sits): bow through it with two cubics that
        // share a tangent there, so the line stays smooth and passes under its label.
        if let (m, _) = worst {
            let along = CGFloat(hypot(m.x - a.x, m.y - a.y) / max(span, 1))
            if along > 0.25 && along < 0.75 {
                let len = max(span, 0.001)
                let tm = CGVector(dx: (b.x - a.x) / len, dy: (b.y - a.y) / len)
                let r1 = max(10, hypot(m.x - a.x, m.y - a.y) * 0.45)
                let r2 = max(10, hypot(b.x - m.x, b.y - m.y) * 0.45)
                return [
                    .cubic(CGPoint(x: a.x + t0.dx * r1, y: a.y + t0.dy * r1),
                           CGPoint(x: m.x - tm.dx * r1, y: m.y - tm.dy * r1), m),
                    .cubic(CGPoint(x: m.x + tm.dx * r2, y: m.y + tm.dy * r2),
                           CGPoint(x: b.x - t1.dx * r2, y: b.y - t1.dy * r2), b),
                ]
            }
        }
        return [.cubic(c1, c2, b)]
    }

    static func curvePath(_ pts: [CGPoint], curved: Bool) -> CGPath {
        let p = CGMutablePath()
        let (start, segs) = curveSegments(pts, curved: curved)
        guard !pts.isEmpty else { return p }
        p.move(to: start)
        for seg in segs {
            switch seg {
            case .line(let q): p.addLine(to: q)
            case .cubic(let c1, let c2, let q): p.addCurve(to: q, control1: c1, control2: c2)
            }
        }
        return p
    }

    /// Dense points along the drawn line, for placing labels exactly on it.
    static func curveSamples(_ pts: [CGPoint], curved: Bool, perSegment: Int = 16) -> [CGPoint] {
        let (start, segs) = curveSegments(pts, curved: curved)
        guard !pts.isEmpty else { return [] }
        var out = [start]
        var cur = start
        for seg in segs {
            switch seg {
            case .line(let q):
                for k in 1...perSegment {
                    let t = CGFloat(k) / CGFloat(perSegment)
                    out.append(CGPoint(x: cur.x + (q.x - cur.x) * t, y: cur.y + (q.y - cur.y) * t))
                }
                cur = q
            case .cubic(let c1, let c2, let q):
                for k in 1...perSegment {
                    let t = CGFloat(k) / CGFloat(perSegment), u = 1 - t
                    let a = u * u * u, b = 3 * u * u * t, c = 3 * u * t * t, d = t * t * t
                    out.append(CGPoint(x: a * cur.x + b * c1.x + c * c2.x + d * q.x,
                                       y: a * cur.y + b * c1.y + c * c2.y + d * q.y))
                }
                cur = q
            }
        }
        return out
    }

    private static func drawLine(_ pts: [CGPoint], _ curved: Bool, _ stroke: StrokeStyle, _ start: Marker, _ end: Marker, _ ctx: CGContext) {
        guard pts.count >= 2 else { return }
        // Pull the line back so it does not poke through filled markers.
        var points = pts
        points[points.count - 1] = retract(points[points.count - 1], from: points[points.count - 2], by: inset(end, stroke.width))
        points[0] = retract(points[0], from: points[1], by: inset(start, stroke.width))
        ctx.saveGState()
        ctx.addPath(curvePath(points, curved: curved))
        apply(stroke, ctx)
        ctx.strokePath()
        ctx.setLineDash(phase: 0, lengths: [])
        drawMarker(end, tip: pts[pts.count - 1], from: pts[pts.count - 2], stroke, ctx)
        drawMarker(start, tip: pts[0], from: pts[1], stroke, ctx)
        ctx.restoreGState()
    }

    private static func inset(_ m: Marker, _ w: CGFloat) -> CGFloat {
        switch m {
        case .arrow: return 7.5
        case .triangleOpen: return 11
        case .diamondFilled, .diamondOpen: return 14
        case .circle: return 8
        default: return 0
        }
    }

    private static func retract(_ p: CGPoint, from q: CGPoint, by d: CGFloat) -> CGPoint {
        guard d > 0 else { return p }
        let dx = p.x - q.x, dy = p.y - q.y
        let len = max(hypot(dx, dy), 0.001)
        let k = min(d, len - 1) / len
        return CGPoint(x: p.x - dx * k, y: p.y - dy * k)
    }

    private static func drawMarker(_ m: Marker, tip: CGPoint, from: CGPoint, _ s: StrokeStyle, _ ctx: CGContext) {
        guard m != .none else { return }
        let angle = atan2(tip.y - from.y, tip.x - from.x)
        ctx.saveGState()
        ctx.translateBy(x: tip.x, y: tip.y)
        ctx.rotate(by: angle)
        ctx.setStrokeColor(s.color.cgColor)
        ctx.setFillColor(s.color.cgColor)
        ctx.setLineWidth(s.width)
        ctx.setLineJoin(.round)
        ctx.setLineCap(.round)
        switch m {
        case .arrow:
            let p = CGMutablePath()
            p.move(to: CGPoint(x: 0.6, y: 0))
            p.addLine(to: CGPoint(x: -8.5, y: -3.8))
            p.addLine(to: CGPoint(x: -8.5, y: 3.8))
            p.closeSubpath()
            ctx.setLineWidth(0.8)
            ctx.addPath(p)
            ctx.drawPath(using: .fillStroke)
        case .openArrow:
            ctx.move(to: CGPoint(x: -9, y: -5))
            ctx.addLine(to: .zero)
            ctx.addLine(to: CGPoint(x: -9, y: 5))
            ctx.strokePath()
        case .triangleOpen:
            let p = CGMutablePath()
            p.move(to: .zero)
            p.addLine(to: CGPoint(x: -12, y: -7))
            p.addLine(to: CGPoint(x: -12, y: 7))
            p.closeSubpath()
            ctx.addPath(p)
            ctx.strokePath()
        case .diamondFilled, .diamondOpen:
            let p = CGMutablePath()
            p.move(to: .zero)
            p.addLine(to: CGPoint(x: -7, y: -5))
            p.addLine(to: CGPoint(x: -14, y: 0))
            p.addLine(to: CGPoint(x: -7, y: 5))
            p.closeSubpath()
            ctx.addPath(p)
            if m == .diamondFilled { ctx.fillPath() } else { ctx.strokePath() }
        case .circle:
            ctx.addEllipse(in: CGRect(x: -8, y: -4, width: 8, height: 8))
            ctx.strokePath()
        case .cross:
            ctx.move(to: CGPoint(x: -9, y: -4.5)); ctx.addLine(to: CGPoint(x: 0, y: 4.5))
            ctx.move(to: CGPoint(x: -9, y: 4.5)); ctx.addLine(to: CGPoint(x: 0, y: -4.5))
            ctx.strokePath()
        case .erOne:
            bar(-6, ctx); bar(-11, ctx)
        case .erZeroOrOne:
            bar(-6, ctx)
            ring(-16, ctx)
        case .erMany:
            crow(ctx); bar(-14, ctx)
        case .erZeroOrMany:
            crow(ctx); ring(-18, ctx)
        case .none:
            break
        }
        ctx.restoreGState()
    }

    private static func bar(_ x: CGFloat, _ ctx: CGContext) {
        ctx.move(to: CGPoint(x: x, y: -6)); ctx.addLine(to: CGPoint(x: x, y: 6)); ctx.strokePath()
    }
    private static func ring(_ x: CGFloat, _ ctx: CGContext) {
        ctx.addEllipse(in: CGRect(x: x - 4, y: -4, width: 8, height: 8)); ctx.strokePath()
    }
    private static func crow(_ ctx: CGContext) {
        ctx.move(to: CGPoint(x: 0, y: -6)); ctx.addLine(to: CGPoint(x: -10, y: 0)); ctx.addLine(to: CGPoint(x: 0, y: 6))
        ctx.move(to: CGPoint(x: 0, y: 0)); ctx.addLine(to: CGPoint(x: -10, y: 0))
        ctx.strokePath()
    }

    // MARK: Text

    private static func drawText(_ s: NSAttributedString, _ rect: CGRect, _ background: NSColor?, _ ctx: CGContext) {
        if let background {
            ctx.saveGState()
            let bg = rect.insetBy(dx: -4, dy: -2)
            ctx.addPath(CGPath(roundedRect: bg, cornerWidth: 4, cornerHeight: 4, transform: nil))
            ctx.setFillColor(background.cgColor)
            ctx.fillPath()
            ctx.restoreGState()
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        s.draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading])
        NSGraphicsContext.restoreGraphicsState()
    }

    // MARK: Export

    /// Renders the scene to PNG at the given pixel scale.
    static func png(_ scene: Scene, scale: CGFloat = 2) -> Data? {
        let w = Int(ceil(scene.size.width * scale)), h = Int(ceil(scene.size.height * scale))
        guard w > 0, h > 0, let ctx = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(scene.background.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: scale, y: -scale)
        draw(scene, in: ctx)
        guard let image = ctx.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }

    /// Renders the scene to a single-page vector PDF.
    static func pdf(_ scene: Scene) -> Data? {
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: scene.size)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else { return nil }
        ctx.beginPDFPage(nil)
        ctx.setFillColor(scene.background.cgColor)
        ctx.fill(box)
        ctx.translateBy(x: 0, y: scene.size.height)
        ctx.scaleBy(x: 1, y: -1)
        draw(scene, in: ctx)
        ctx.endPDFPage()
        ctx.closePDF()
        return data as Data
    }
}
