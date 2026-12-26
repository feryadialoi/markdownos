import AppKit

/// Shared parsing and drawing helpers for the graph-shaped Mermaid diagrams
/// (flowchart, class, state, ER). Everything visual goes through DiagramStyle.

// MARK: - Source preprocessing

struct MermaidLine {
    let number: Int
    let text: String
}

enum MermaidSource {
    /// Trimmed, non-empty, non-comment lines plus the front matter title, if any.
    static func lines(_ source: String) -> (lines: [MermaidLine], title: String?) {
        let raw = source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var title: String?
        var start = 0
        while start < raw.count, raw[start].trimmingCharacters(in: .whitespaces).isEmpty { start += 1 }
        if start < raw.count, raw[start].trimmingCharacters(in: .whitespaces) == "---" {
            var i = start + 1
            while i < raw.count, raw[i].trimmingCharacters(in: .whitespaces) != "---" {
                let t = raw[i].trimmingCharacters(in: .whitespaces)
                if t.hasPrefix("title:") {
                    title = unquote(String(t.dropFirst(6)).trimmingCharacters(in: .whitespaces))
                }
                i += 1
            }
            if i < raw.count { start = i + 1 } else { start = raw.count }
        }
        var out: [MermaidLine] = []
        if start < raw.count {
            for idx in start..<raw.count {
                let t = raw[idx].trimmingCharacters(in: .whitespaces)
                if t.isEmpty || t.hasPrefix("%%") { continue }
                if t.hasPrefix("accTitle") || t.hasPrefix("accDescr") { continue }
                if t.hasPrefix("title ") {
                    title = title ?? String(t.dropFirst(6)).trimmingCharacters(in: .whitespaces)
                    continue
                }
                out.append(MermaidLine(number: idx + 1, text: t))
            }
        }
        return (out, title?.isEmpty == true ? nil : title)
    }

    static func unquote(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespaces)
        if t.count >= 2, (t.hasPrefix("\"") && t.hasSuffix("\"")) || (t.hasPrefix("'") && t.hasSuffix("'")) {
            t = String(t.dropFirst().dropLast())
        }
        return t
    }

    /// Label text as plain words: quotes removed, `<br>` as newlines, markdown marks dropped.
    static func label(_ s: String) -> String {
        var t = unquote(s)
        if t.hasPrefix("`") && t.hasSuffix("`") && t.count >= 2 { t = String(t.dropFirst().dropLast()) }
        for br in ["<br/>", "<br />", "<br>", "<BR>", "<BR/>", "\\n"] { t = t.replacingOccurrences(of: br, with: "\n") }
        t = t.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "__", with: "")
        t = t.replacingOccurrences(of: "#quot;", with: "\"").replacingOccurrences(of: "#amp;", with: "&")
            .replacingOccurrences(of: "#lt;", with: "<").replacingOccurrences(of: "#gt;", with: ">")
            .replacingOccurrences(of: "#35;", with: "#").replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
        if let rx = try? NSRegularExpression(pattern: "(?i)</?(b|i|u|em|strong|span|code|small|big|sup|sub|p|div|font|center)(\\s[^>]*)?>") {
            t = rx.stringByReplacingMatches(in: t, range: NSRange(t.startIndex..., in: t), withTemplate: "")
        }
        return t.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: "\n")
    }

    static func direction(_ s: String) -> LayoutGraph.Direction? {
        switch s.uppercased() {
        case "TB", "TD": return .TB
        case "BT": return .BT
        case "LR": return .LR
        case "RL": return .RL
        default: return nil
        }
    }

    /// Generic `~T~` notation as `<T>`.
    static func generics(_ s: String) -> String {
        guard s.contains("~") else { return s }
        var out = ""
        var open = true
        for ch in s {
            if ch == "~" { out.append(open ? "<" : ">"); open.toggle() } else { out.append(ch) }
        }
        return out
    }
}

/// Small cached regex helper. Returns capture groups (index 0 is the whole match).
enum RX {
    private static var cache: [String: NSRegularExpression] = [:]

    static func regex(_ pattern: String) -> NSRegularExpression? {
        if let r = cache[pattern] { return r }
        let r = try? NSRegularExpression(pattern: pattern)
        cache[pattern] = r
        return r
    }

    static func match(_ pattern: String, _ s: String) -> [String?]? {
        guard let rx = regex(pattern),
              let m = rx.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (0..<m.numberOfRanges).map { i in
            guard let r = Range(m.range(at: i), in: s) else { return nil }
            return String(s[r])
        }
    }
}

// MARK: - Geometry

enum GraphGeometry {
    /// Moves the first (or last) point of a polyline onto the outline of a shape, along the
    /// direction toward the next point. dagre only knows bounding boxes.
    static func clip(_ pts: inout [CGPoint], atStart: Bool, kind: ShapeKind, rect: CGRect) {
        guard pts.count >= 2, kind != .rect else { return }
        let path = SceneRenderer.shapePath(kind == .bar ? .rect : kind, rect)
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let neighbor = atStart ? pts[1] : pts[pts.count - 2]
        let endpoint = atStart ? pts[0] : pts[pts.count - 1]
        var outside = neighbor
        if path.contains(outside) { outside = endpoint }
        if path.contains(outside) || !path.contains(center) { return }
        var a = center, b = outside
        for _ in 0..<22 {
            let m = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
            if path.contains(m) { a = m } else { b = m }
        }
        if atStart { pts[0] = b } else { pts[pts.count - 1] = b }
    }

    /// Makes the last stretch of an edge leave (or enter) the box straight through the
    /// nearest side, so arrowheads and crow's feet sit square to the box.
    static func squareEnd(_ pts: inout [CGPoint], atStart: Bool, rect: CGRect, length: CGFloat = 18) {
        guard pts.count >= 2 else { return }
        let e = atStart ? pts[0] : pts[pts.count - 1]
        let n = atStart ? pts[1] : pts[pts.count - 2]
        let sides: [(CGFloat, CGVector)] = [
            (abs(e.y - rect.minY), CGVector(dx: 0, dy: -1)), (abs(e.y - rect.maxY), CGVector(dx: 0, dy: 1)),
            (abs(e.x - rect.minX), CGVector(dx: -1, dy: 0)), (abs(e.x - rect.maxX), CGVector(dx: 1, dy: 0)),
        ]
        var normal = sides.min { $0.0 < $1.0 }!.1
        // On a shape that is not a box (diamond, circle), prefer the side the edge travels to.
        if rect.insetBy(dx: 2, dy: 2).contains(e) {
            let dx = n.x - e.x, dy = n.y - e.y
            normal = abs(dx) > abs(dy) ? CGVector(dx: dx > 0 ? 1 : -1, dy: 0) : CGVector(dx: 0, dy: dy > 0 ? 1 : -1)
        }
        let along = (n.x - e.x) * normal.dx + (n.y - e.y) * normal.dy
        let across = abs((n.x - e.x) * normal.dy - (n.y - e.y) * normal.dx)
        if along > 0 && across < 1 { return }
        if along < length * 0.6 { return }
        let stub = CGPoint(x: e.x + normal.dx * length, y: e.y + normal.dy * length)
        if atStart { pts.insert(stub, at: 1) } else { pts.insert(stub, at: pts.count - 1) }
    }

    /// Cuts the polyline where it enters (end) or leaves (start) a cluster rectangle.
    static func trim(_ pts: [CGPoint], atStart: Bool, to rect: CGRect) -> [CGPoint] {
        var p = atStart ? Array(pts.reversed()) : pts
        guard p.count >= 2, !rect.contains(p[0]) else { return pts }
        for i in 1..<p.count where rect.contains(p[i]) {
            let hit = intersect(p[i - 1], p[i], rect) ?? p[i]
            p = Array(p[0..<i]) + [hit]
            break
        }
        return atStart ? p.reversed() : p
    }

    private static func intersect(_ a: CGPoint, _ b: CGPoint, _ r: CGRect) -> CGPoint? {
        var best: (CGFloat, CGPoint)?
        let dx = b.x - a.x, dy = b.y - a.y
        func consider(_ t: CGFloat) {
            guard t >= 0, t <= 1 else { return }
            let q = CGPoint(x: a.x + dx * t, y: a.y + dy * t)
            guard q.x >= r.minX - 0.5, q.x <= r.maxX + 0.5, q.y >= r.minY - 0.5, q.y <= r.maxY + 0.5 else { return }
            if best == nil || t < best!.0 { best = (t, q) }
        }
        if dx != 0 { consider((r.minX - a.x) / dx); consider((r.maxX - a.x) / dx) }
        if dy != 0 { consider((r.minY - a.y) / dy); consider((r.maxY - a.y) / dy) }
        return best?.1
    }

    /// Dense samples along the drawn line (shared with SceneRenderer.curvePath).
    static func samples(_ pts: [CGPoint], curved: Bool) -> [CGPoint] {
        SceneRenderer.curveSamples(pts, curved: curved)
    }

    static func length(_ pts: [CGPoint], curved: Bool) -> CGFloat {
        let s = samples(pts, curved: curved)
        guard s.count >= 2 else { return 0 }
        return (1..<s.count).reduce(0) { $0 + hypot(s[$1].x - s[$1 - 1].x, s[$1].y - s[$1 - 1].y) }
    }

    static func nearest(on pts: [CGPoint], curved: Bool, to target: CGPoint) -> CGPoint {
        let s = samples(pts, curved: curved)
        return s.min { hypot($0.x - target.x, $0.y - target.y) < hypot($1.x - target.x, $1.y - target.y) } ?? target
    }

    /// Point at arc distance `d` from the start (or end) of the drawn line, and the unit
    /// direction pointing into the line.
    static func along(_ pts: [CGPoint], curved: Bool, fromStart: Bool, distance d: CGFloat) -> (CGPoint, CGVector) {
        var s = samples(pts, curved: curved)
        if !fromStart { s.reverse() }
        guard s.count >= 2 else { return (s.first ?? .zero, CGVector(dx: 0, dy: 1)) }
        var acc: CGFloat = 0
        for i in 1..<s.count {
            let seg = hypot(s[i].x - s[i - 1].x, s[i].y - s[i - 1].y)
            if acc + seg >= d || i == s.count - 1 {
                let t = seg > 0 ? min(1, (d - acc) / seg) : 0
                let p = CGPoint(x: s[i - 1].x + (s[i].x - s[i - 1].x) * t, y: s[i - 1].y + (s[i].y - s[i - 1].y) * t)
                let len = max(seg, 0.001)
                return (p, CGVector(dx: (s[i].x - s[i - 1].x) / len, dy: (s[i].y - s[i - 1].y) / len))
            }
            acc += seg
        }
        return (s[0], CGVector(dx: 0, dy: 1))
    }

    static func bounds(_ items: [SceneItem]) -> CGRect {
        var b = CGRect.null
        for item in items {
            switch item {
            case let .shape(_, rect, _, _, _):
                b = b.union(rect)
            case let .line(points, _, stroke, _, _):
                for p in points { b = b.union(CGRect(x: p.x - 7, y: p.y - 7, width: 14, height: 14 + stroke.width)) }
            case let .text(_, rect, bg):
                b = b.union(bg == nil ? rect : rect.insetBy(dx: -4, dy: -2))
            case let .path(path, _, _):
                b = b.union(path.boundingBoxOfPath)
            }
        }
        return b.isNull ? .zero : b
    }
}

// MARK: - Drawing

/// One compartment box (UML class, ER entity, state with description): a header with an
/// optional stereotype and a title, followed by sections of left-aligned rows. Columns within
/// a section line up across rows.
@MainActor
struct CompartmentBox {
    var stereotype: NSAttributedString?
    var title: NSAttributedString
    var sections: [[[NSAttributedString]]] = []
    var minWidth: CGFloat = 0

    static let padX: CGFloat = 14
    static let headerPadY: CGFloat = 9
    static let sectionPadY: CGFloat = 7
    static let rowGap: CGFloat = 3
    static let columnGap: CGFloat = 14

    private func columnWidths(_ rows: [[NSAttributedString]]) -> [CGFloat] {
        var widths: [CGFloat] = []
        for row in rows {
            for (i, cell) in row.enumerated() {
                let w = SceneText.measure(cell).width
                if i >= widths.count { widths.append(w) } else { widths[i] = max(widths[i], w) }
            }
        }
        return widths
    }

    private func rowHeight(_ row: [NSAttributedString]) -> CGFloat {
        row.map { SceneText.measure($0).height }.max() ?? 0
    }

    private var nonEmptySections: [[[NSAttributedString]]] { sections.filter { !$0.isEmpty } }

    var headerHeight: CGFloat {
        var h = SceneText.measure(title).height
        if let stereotype { h += SceneText.measure(stereotype).height + 1 }
        return h + Self.headerPadY * 2
    }

    func size(_ style: DiagramStyle) -> CGSize {
        var w = SceneText.measure(title).width
        if let stereotype { w = max(w, SceneText.measure(stereotype).width) }
        var h = headerHeight
        for section in nonEmptySections {
            let cols = columnWidths(section)
            let sw = cols.reduce(0, +) + CGFloat(max(0, cols.filter { $0 > 0 }.count - 1)) * Self.columnGap
            w = max(w, sw)
            h += Self.sectionPadY * 2 + section.map(rowHeight).reduce(0, +) + CGFloat(max(0, section.count - 1)) * Self.rowGap
        }
        let width = max(w + Self.padX * 2, minWidth, style.nodeMinSize.width)
        return CGSize(width: ceil(width), height: ceil(max(h, style.nodeMinSize.height)))
    }

    func draw(in r: CGRect, style: DiagramStyle, fill: NSColor, stroke: StrokeStyle, into items: inout [SceneItem]) {
        let theme = style.theme
        let radius = style.cornerRadius
        items.append(.shape(.roundedRect(radius), rect: r, fill: fill, stroke: nil, shadow: true))
        let sections = nonEmptySections
        let hh = sections.isEmpty ? r.height : headerHeight
        if !sections.isEmpty {
            // A faint tint marks the header without adding a new color.
            let header = CGRect(x: r.minX, y: r.minY, width: r.width, height: hh)
            items.append(.path(Self.topRounded(header, radius), fill: stroke.color.withAlphaComponent(theme.dark ? 0.16 : 0.10), stroke: nil))
        }
        var y = r.minY + (hh - (headerHeight - Self.headerPadY * 2)) / 2
        if let stereotype {
            let s = SceneText.measure(stereotype)
            items.append(.text(stereotype, rect: CGRect(x: r.midX - s.width / 2 - 1, y: y, width: s.width + 2, height: s.height), background: nil))
            y += s.height + 1
        }
        let ts = SceneText.measure(title)
        items.append(.text(title, rect: CGRect(x: r.midX - ts.width / 2 - 1, y: y, width: ts.width + 2, height: ts.height), background: nil))

        y = r.minY + hh
        let sep = StrokeStyle(color: stroke.color.withAlphaComponent(0.55), width: 1)
        for section in sections {
            let line = CGMutablePath()
            line.move(to: CGPoint(x: r.minX, y: y))
            line.addLine(to: CGPoint(x: r.maxX, y: y))
            items.append(.path(line, fill: nil, stroke: sep))
            y += Self.sectionPadY
            let cols = columnWidths(section)
            for row in section {
                var x = r.minX + Self.padX
                let rh = rowHeight(row)
                for (i, cell) in row.enumerated() {
                    let s = SceneText.measure(cell)
                    if s.width > 0 {
                        items.append(.text(cell, rect: CGRect(x: x, y: y + (rh - s.height) / 2, width: s.width + 2, height: s.height), background: nil))
                    }
                    if cols[i] > 0 { x += cols[i] + Self.columnGap }
                }
                y += rh + Self.rowGap
            }
            y += Self.sectionPadY - Self.rowGap
        }
        items.append(.shape(.roundedRect(radius), rect: r, fill: nil, stroke: stroke, shadow: false))
    }

    static func topRounded(_ r: CGRect, _ radius: CGFloat) -> CGPath {
        let p = CGMutablePath()
        let rr = min(radius, r.width / 2, r.height / 2)
        p.move(to: CGPoint(x: r.minX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + rr))
        p.addArc(tangent1End: CGPoint(x: r.minX, y: r.minY), tangent2End: CGPoint(x: r.minX + rr, y: r.minY), radius: rr)
        p.addLine(to: CGPoint(x: r.maxX - rr, y: r.minY))
        p.addArc(tangent1End: CGPoint(x: r.maxX, y: r.minY), tangent2End: CGPoint(x: r.maxX, y: r.minY + rr), radius: rr)
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

@MainActor
struct GraphPainter {
    let style: DiagramStyle
    var theme: ResolvedTheme { style.theme }

    init(_ style: DiagramStyle) { self.style = style }

    static let labelPad = CGSize(width: 14, height: 8)

    /// Space to reserve in the layout for an edge label (text plus its chip and air).
    func edgeLabelSize(_ text: String?) -> CGSize {
        guard let text, !text.isEmpty else { return .zero }
        let s = style.measure(style.edgeLabel(text), maxWidth: 170)
        return CGSize(width: s.width + Self.labelPad.width, height: s.height + Self.labelPad.height)
    }

    func clusterTitle(_ title: String) -> NSAttributedString {
        SceneText.string(title, style.clusterTitleFont, theme.secondaryText, align: .left)
    }

    func clusterTitleHeight(_ title: String) -> CGFloat {
        title.isEmpty ? 4 : style.measure(clusterTitle(title), maxWidth: 400).height + 6
    }

    func clusterMinWidth(_ title: String) -> CGFloat {
        title.isEmpty ? 0 : style.measure(clusterTitle(title), maxWidth: 400).width + 28
    }

    func drawCluster(_ r: CGRect, title: String, into items: inout [SceneItem]) {
        items.append(.shape(.roundedRect(style.clusterRadius), rect: r, fill: theme.clusterFill, stroke: style.clusterStroke, shadow: false))
        guard !title.isEmpty else { return }
        let t = clusterTitle(title)
        let s = style.measure(t, maxWidth: 400)
        items.append(.text(t, rect: CGRect(x: r.minX + 12, y: r.minY + 9, width: s.width + 2, height: s.height), background: nil))
    }

    func drawEdge(_ pts: [CGPoint], stroke: StrokeStyle, start: Marker = .none, end: Marker = .arrow,
                  curved: Bool = true, into items: inout [SceneItem]) {
        guard pts.count >= 2 else { return }
        items.append(.line(points: pts, curved: curved, stroke: stroke, start: start, end: end))
    }

    /// Chip color for a label: the cluster fill when it sits inside a cluster.
    func chipBackground(at p: CGPoint?, clusters: [CGRect]) -> NSColor {
        guard let p, clusters.contains(where: { $0.contains(p) }) else { return style.edgeLabelBackground }
        return theme.clusterFill
    }

    /// Places a note beside a target box: preferred side, opposite side, above, below,
    /// then further out on the preferred side.
    func placeNote(size: CGSize, beside target: CGRect, left: Bool, avoiding occupied: [CGRect]) -> CGRect {
        let gap: CGFloat = 28
        let l = CGRect(x: target.minX - gap - size.width, y: target.midY - size.height / 2, width: size.width, height: size.height)
        let r = CGRect(x: target.maxX + gap, y: target.midY - size.height / 2, width: size.width, height: size.height)
        let up = CGRect(x: target.midX - size.width / 2, y: target.minY - gap - size.height, width: size.width, height: size.height)
        let down = CGRect(x: target.midX - size.width / 2, y: target.maxY + gap, width: size.width, height: size.height)
        func free(_ c: CGRect) -> Bool { !occupied.contains { $0.insetBy(dx: -8, dy: -8).intersects(c) } }
        for c in (left ? [l, r, up, down] : [r, l, up, down]) where free(c) { return c }
        var c = left ? l : r
        while let hit = occupied.first(where: { $0.insetBy(dx: -8, dy: -8).intersects(c) }) {
            c.origin.x = left ? hit.minX - 16 - size.width : hit.maxX + 16
        }
        return c
    }

    /// Dashed connector from a box to its note, between the facing sides.
    func drawNoteConnector(from t: CGRect, to n: CGRect, into items: inout [SceneItem]) {
        let a: CGPoint, b: CGPoint
        if n.minX >= t.maxX { a = CGPoint(x: t.maxX, y: t.midY); b = CGPoint(x: n.minX, y: n.midY) }
        else if n.maxX <= t.minX { a = CGPoint(x: t.minX, y: t.midY); b = CGPoint(x: n.maxX, y: n.midY) }
        else if n.maxY <= t.minY { a = CGPoint(x: t.midX, y: t.minY); b = CGPoint(x: n.midX, y: n.maxY) }
        else { a = CGPoint(x: t.midX, y: t.maxY); b = CGPoint(x: n.midX, y: n.minY) }
        items.append(.line(points: [a, b], curved: false, stroke: StrokeStyle(color: theme.noteStroke, width: 1, dash: [3, 3]),
                           start: .none, end: .none))
    }

    func drawEdgeLabel(_ text: String, near target: CGPoint?, on pts: [CGPoint], curved: Bool = true,
                       background: NSColor? = nil, selfLoop: Bool = false, into items: inout [SceneItem]) {
        guard !text.isEmpty, pts.count >= 2 else { return }
        let s = style.edgeLabel(text)
        let size = style.measure(s, maxWidth: 170)
        // A self loop is short: the label sits in the space layout kept for it, beside the loop.
        if selfLoop, let c = target {
            items.append(.text(s, rect: CGRect(x: c.x - size.width / 2, y: c.y - size.height / 2, width: size.width + 1, height: size.height),
                               background: nil))
            return
        }
        let total = GraphGeometry.length(pts, curved: curved)
        var mid = target.map { GraphGeometry.nearest(on: pts, curved: curved, to: $0) }
            ?? GraphGeometry.along(pts, curved: curved, fromStart: true, distance: total / 2).0
        // An edge cut at a cluster border can leave the layout's label spot on the end.
        let ends = [pts[0], pts[pts.count - 1]]
        if ends.contains(where: { hypot($0.x - mid.x, $0.y - mid.y) < max(size.width, size.height) / 2 + 14 }) {
            mid = GraphGeometry.along(pts, curved: curved, fromStart: true, distance: total / 2).0
        }
        // Too short to carry a chip: set the text beside the line instead.
        let along = abs(pts[pts.count - 1].x - pts[0].x) > abs(pts[pts.count - 1].y - pts[0].y) ? size.width : size.height
        if total < along + 28 {
            let horizontal = abs(pts[pts.count - 1].x - pts[0].x) >= abs(pts[pts.count - 1].y - pts[0].y)
            let c = horizontal ? CGPoint(x: mid.x, y: mid.y - size.height / 2 - 5) : CGPoint(x: mid.x + size.width / 2 + 7, y: mid.y)
            items.append(.text(s, rect: CGRect(x: c.x - size.width / 2, y: c.y - size.height / 2, width: size.width + 1, height: size.height),
                               background: nil))
            return
        }
        let rect = CGRect(x: mid.x - size.width / 2, y: mid.y - size.height / 2, width: size.width + 1, height: size.height)
        items.append(.text(s, rect: rect, background: background ?? style.edgeLabelBackground))
    }

    /// Small text next to one end of an edge (UML multiplicity). Tries a few spots so it
    /// does not sit on another label.
    func drawEndLabel(_ text: String, on pts: [CGPoint], atStart: Bool, curved: Bool = true,
                      avoiding taken: inout [CGRect], into items: inout [SceneItem]) {
        guard !text.isEmpty, pts.count >= 2 else { return }
        let s = SceneText.string(text, style.edgeLabelFont, theme.secondaryText)
        let size = style.measure(s)
        var best: CGRect?
        search: for d in [22.0, 14.0, 32.0] as [CGFloat] {
            let (p, dir) = GraphGeometry.along(pts, curved: curved, fromStart: atStart, distance: d)
            for side in [1.0, -1.0] as [CGFloat] {
                let normal = CGVector(dx: -dir.dy * side, dy: dir.dx * side)
                let off = abs(normal.dx) * (size.width / 2 + 6) + abs(normal.dy) * (size.height / 2 + 4)
                let c = CGPoint(x: p.x + normal.dx * off, y: p.y + normal.dy * off)
                let r = CGRect(x: c.x - size.width / 2, y: c.y - size.height / 2, width: size.width + 1, height: size.height)
                if best == nil { best = r }
                if !taken.contains(where: { $0.insetBy(dx: -2, dy: -2).intersects(r) }) { best = r; break search }
            }
        }
        guard let r = best else { return }
        taken.append(r)
        items.append(.text(s, rect: r, background: nil))
    }

    /// A note card with a folded corner.
    func noteSize(_ text: String) -> CGSize {
        let s = style.measure(noteText(text), maxWidth: 180)
        return CGSize(width: max(s.width + 24, 60), height: max(s.height + 16, 34))
    }

    func noteText(_ text: String) -> NSAttributedString {
        SceneText.string(text, style.nodeSecondaryFont, theme.text, align: .left)
    }

    func drawNote(_ text: String, in r: CGRect, into items: inout [SceneItem]) {
        let fold: CGFloat = 9
        let p = CGMutablePath()
        p.move(to: CGPoint(x: r.minX + 4, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - fold, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY + fold))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - 4))
        p.addQuadCurve(to: CGPoint(x: r.maxX - 4, y: r.maxY), control: CGPoint(x: r.maxX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX + 4, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.minX, y: r.maxY - 4), control: CGPoint(x: r.minX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + 4))
        p.addQuadCurve(to: CGPoint(x: r.minX + 4, y: r.minY), control: CGPoint(x: r.minX, y: r.minY))
        p.closeSubpath()
        let stroke = StrokeStyle(color: theme.noteStroke, width: 1)
        items.append(.path(p, fill: theme.noteFill, stroke: stroke))
        let f = CGMutablePath()
        f.move(to: CGPoint(x: r.maxX - fold, y: r.minY))
        f.addLine(to: CGPoint(x: r.maxX - fold, y: r.minY + fold))
        f.addLine(to: CGPoint(x: r.maxX, y: r.minY + fold))
        items.append(.path(f, fill: nil, stroke: stroke))
        let t = noteText(text)
        let s = style.measure(t, maxWidth: 180)
        items.append(.text(t, rect: CGRect(x: r.minX + 12, y: r.midY - s.height / 2, width: s.width + 2, height: s.height), background: nil))
    }

    /// Adds the items and finishes the scene with the shared margins and title.
    func finish(_ items: [SceneItem], title: String?) -> Scene {
        var scene = Scene(background: theme.background)
        scene.items = items
        style.finish(&scene, contentBounds: GraphGeometry.bounds(items), titleText: title)
        return scene
    }
}
