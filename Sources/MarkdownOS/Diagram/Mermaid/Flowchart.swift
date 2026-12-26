import AppKit

/// Mermaid `flowchart` / `graph`, parsed natively and drawn with the shared diagram style.
@MainActor
enum Flowchart {
    enum Shape {
        case rect, rounded, stadium, subroutine, cylinder, circle, doubleCircle, flag
        case diamond, hexagon, leanRight, leanLeft, trapezoid, trapezoidAlt
    }

    enum LineKind { case normal, dotted, thick, invisible }

    struct Link {
        var kind: LineKind = .normal
        var start: Marker = .none
        var end: Marker = .none
        var label: String?
        var length = 1
    }

    struct NodeRef {
        var id: String
        var shape: Shape?
        var label: String?
    }

    struct Node {
        var id: String
        var label: String
        var shape: Shape = .rect
        var parent: String?
    }

    struct Edge { var from: String; var to: String; var link: Link }
    struct Subgraph { var id: String; var title: String; var parent: String? }

    final class Model {
        var direction: LayoutGraph.Direction = .TB
        var nodes: [String: Node] = [:]
        var order: [String] = []
        var edges: [Edge] = []
        var subgraphs: [Subgraph] = []
        var stack: [String] = []

        func touch(_ ref: NodeRef) {
            var n = nodes[ref.id] ?? Node(id: ref.id, label: ref.id)
            if nodes[ref.id] == nil { order.append(ref.id) }
            if let s = ref.shape { n.shape = s }
            if let l = ref.label { n.label = l }
            if n.parent == nil, let top = stack.last, top != ref.id { n.parent = top }
            nodes[ref.id] = n
        }
    }

    // MARK: Parse

    static func parse(_ lines: [MermaidLine]) throws -> Model {
        let m = Model()
        var sawHeader = false
        for line in lines {
            for stmt in splitStatements(line.text) {
                let t = stmt.trimmingCharacters(in: .whitespaces)
                if t.isEmpty { continue }
                if !sawHeader {
                    let words = t.split(separator: " ", maxSplits: 1).map(String.init)
                    if words.first == "flowchart" || words.first == "graph" || words.first == "flowchart-elk" {
                        sawHeader = true
                        if words.count > 1, let d = MermaidSource.direction(words[1].trimmingCharacters(in: .whitespaces)) { m.direction = d }
                        continue
                    }
                }
                statement(t, m)
            }
        }
        // A name used as a subgraph id is the cluster, not a node.
        let sgIDs = Set(m.subgraphs.map(\.id))
        m.order.removeAll { sgIDs.contains($0) }
        for id in sgIDs { m.nodes[id] = nil }
        if m.nodes.isEmpty { throw DiagramError.empty }
        return m
    }

    /// Splits on `;` outside quotes and brackets.
    static func splitStatements(_ s: String) -> [String] {
        var out: [String] = []
        var cur = ""
        var quote = false
        var depth = 0
        for ch in s {
            if ch == "\"" { quote.toggle() }
            if !quote {
                if "[({".contains(ch) { depth += 1 }
                if "])}".contains(ch) { depth = max(0, depth - 1) }
                if ch == ";" && depth == 0 { out.append(cur); cur = ""; continue }
            }
            cur.append(ch)
        }
        out.append(cur)
        return out
    }

    private static let ignored = ["classDef ", "class ", "style ", "linkStyle ", "click ", "callback ", "link "]

    static func statement(_ t: String, _ m: Model) {
        if ignored.contains(where: { t.hasPrefix($0) }) { return }
        if t == "end" {
            if !m.stack.isEmpty { m.stack.removeLast() }
            return
        }
        if t.hasPrefix("direction ") { return }
        if t == "subgraph" || t.hasPrefix("subgraph ") {
            let rest = String(t.dropFirst(8)).trimmingCharacters(in: .whitespaces)
            var id = "", title = ""
            if let g = RX.match(#"^([^\s\[\"]+)\s*\[(.*)\]$"#, rest) {
                id = g[1] ?? ""
                title = MermaidSource.label(g[2] ?? "")
            } else if rest.hasPrefix("\"") {
                id = "subgraph-\(m.subgraphs.count)"
                title = MermaidSource.label(rest)
            } else {
                id = rest.isEmpty ? "subgraph-\(m.subgraphs.count)" : rest
                title = MermaidSource.label(rest)
            }
            if m.subgraphs.contains(where: { $0.id == id }) { id += "-\(m.subgraphs.count)" }
            m.subgraphs.append(Subgraph(id: id, title: title, parent: m.stack.last))
            m.stack.append(id)
            return
        }
        var c = Cursor(Array(t))
        guard var left = c.readGroup() else { return }
        left.forEach(m.touch)
        while true {
            c.skipSpaces()
            if c.atEnd { break }
            guard let link = c.readLink() else { break }
            guard let right = c.readGroup() else { break }
            right.forEach(m.touch)
            for a in left { for b in right { m.edges.append(Edge(from: a.id, to: b.id, link: link)) } }
            left = right
        }
    }

    struct Cursor {
        let c: [Character]
        var i = 0
        init(_ c: [Character]) { self.c = c }

        var atEnd: Bool { i >= c.count }
        func ch(_ k: Int = 0) -> Character? { i + k < c.count ? c[i + k] : nil }
        mutating func skipSpaces() { while let x = ch(), x == " " || x == "\t" { i += 1 } }
        func has(_ s: String) -> Bool {
            var k = 0
            for x in s { if ch(k) != x { return false }; k += 1 }
            return true
        }
        var rest: String { i < c.count ? String(c[i...]) : "" }

        static func isID(_ x: Character) -> Bool { x.isLetter || x.isNumber || x == "_" }

        mutating func readID() -> String? {
            let start = i
            while let x = ch() {
                if Self.isID(x) { i += 1; continue }
                if (x == "-" || x == "."), i > start, let n = ch(1), Self.isID(n) { i += 1; continue }
                break
            }
            return i > start ? String(c[start..<i]) : nil
        }

        mutating func readGroup() -> [NodeRef]? {
            var refs: [NodeRef] = []
            while true {
                skipSpaces()
                guard let r = readNode() else { break }
                refs.append(r)
                skipSpaces()
                if ch() == "&" { i += 1; continue }
                break
            }
            return refs.isEmpty ? nil : refs
        }

        private static let shapes: [(String, [String], Shape)] = [
            ("(((", [")))"], .doubleCircle), ("((", ["))"], .circle), ("([", ["])"], .stadium),
            ("[[", ["]]"], .subroutine), ("[(", [")]"], .cylinder), ("{{", ["}}"], .hexagon),
            ("[/", ["/]", "\\]"], .leanRight), ("[\\", ["\\]", "/]"], .leanLeft),
            ("(", [")"], .rounded), ("[", ["]"], .rect), ("{", ["}"], .diamond), (">", ["]"], .flag),
        ]

        mutating func readNode() -> NodeRef? {
            guard let id = readID() else { return nil }
            var ref = NodeRef(id: id)
            if has("@{") {
                readAttributes(&ref)
            } else {
                for (open, closers, shape) in Self.shapes where has(open) {
                    let save = i
                    i += open.count
                    if let (text, closer) = readLabel(closers) {
                        ref.label = MermaidSource.label(text)
                        ref.shape = shape
                        if shape == .leanRight && closer == "\\]" { ref.shape = .trapezoid }
                        if shape == .leanLeft && closer == "/]" { ref.shape = .trapezoidAlt }
                    } else {
                        i = save
                    }
                    break
                }
            }
            if has(":::") {
                i += 3
                _ = readID()
            }
            return ref
        }

        /// Reads label text up to the first closer; quoted labels may contain closers.
        mutating func readLabel(_ closers: [String]) -> (String, String)? {
            var text = ""
            if ch() == "\"" {
                i += 1
                let start = i
                while let x = ch(), x != "\"" { i += 1 }
                guard !atEnd else { return nil }
                text = "\"" + String(c[start..<i]) + "\""
                i += 1
                skipSpaces()
                for cl in closers where has(cl) { i += cl.count; return (text, cl) }
                return nil
            }
            let start = i
            while !atEnd {
                for cl in closers where has(cl) {
                    text = String(c[start..<i])
                    i += cl.count
                    return (text, cl)
                }
                i += 1
            }
            return nil
        }

        /// New-style `id@{ shape: diamond, label: "Text" }`.
        mutating func readAttributes(_ ref: inout NodeRef) {
            i += 2
            let start = i
            var quote = false
            while let x = ch() {
                if x == "\"" { quote.toggle() }
                if x == "}" && !quote { break }
                i += 1
            }
            let body = String(c[start..<min(i, c.count)])
            if !atEnd { i += 1 }
            if let g = RX.match(#"label\s*:\s*("[^"]*"|[^,}]+)"#, body), let l = g[1] {
                ref.label = MermaidSource.label(l.trimmingCharacters(in: .whitespaces))
            }
            if let g = RX.match(#"shape\s*:\s*([\w-]+)"#, body), let s = g[1] {
                switch s.lowercased() {
                case "rounded", "event": ref.shape = .rounded
                case "stadium", "pill", "terminal": ref.shape = .stadium
                case "subproc", "subroutine", "fr-rect", "framed-rectangle": ref.shape = .subroutine
                case "cyl", "cylinder", "database", "db": ref.shape = .cylinder
                case "circle", "circ", "sm-circ", "small-circle", "start": ref.shape = .circle
                case "dbl-circ", "double-circle", "fr-circ", "stop": ref.shape = .doubleCircle
                case "diam", "diamond", "decision", "question": ref.shape = .diamond
                case "hex", "hexagon", "prepare": ref.shape = .hexagon
                case "lean-r", "lean-right", "in-out": ref.shape = .leanRight
                case "lean-l", "lean-left", "out-in": ref.shape = .leanLeft
                case "trap-b", "trapezoid", "priority": ref.shape = .trapezoid
                case "trap-t", "inv-trapezoid", "manual": ref.shape = .trapezoidAlt
                case "odd", "flag": ref.shape = .flag
                default: ref.shape = .rect
                }
            }
            if ref.shape == nil { ref.shape = .rect }
        }

        private mutating func advance(_ matched: String) { i += matched.count }

        private static func marker(_ s: String?) -> Marker {
            switch s {
            case ">", "<": return .arrow
            case "o": return .circle
            case "x": return .cross
            default: return .none
            }
        }

        private static func kind(_ body: String) -> LineKind {
            if body.contains("=") { return .thick }
            if body.contains(".") { return .dotted }
            return .normal
        }

        private static func length(_ body: String, hasEnd: Bool) -> Int {
            if body.contains(".") { return max(1, body.filter { $0 == "." }.count) }
            let n = body.count
            return max(1, n - (hasEnd ? 1 : 2))
        }

        /// A separator after an `o` / `x` end marker, so `--obj` stays a node name.
        private func markerOK(after count: Int) -> Bool {
            guard let x = ch(count) else { return true }
            return !Self.isID(x)
        }

        mutating func readLink() -> Link? {
            skipSpaces()
            let s = rest
            if let g = RX.match("^~{3,}", s), let all = g[0] {
                advance(all)
                return Link(kind: .invisible, length: max(1, all.count - 2))
            }
            if let g = RX.match(#"^([<ox])?(-{2,}|={2,}|-\.+-)([>ox])?"#, s), var all = g[0], let body = g[2] {
                var endC = g[3]
                let startC = g[1]
                // `--xB` is a cross edge to B, but `---oops` is an open link to `oops`.
                if let e = endC, e == "o" || e == "x", !markerOK(after: all.count), startC != nil || body.count >= 3 {
                    endC = nil
                    all.removeLast()
                }
                if startC != nil || endC != nil || body.count >= 3 {
                    advance(all)
                    var link = Link(kind: Self.kind(body), start: Self.marker(startC), end: Self.marker(endC),
                                    length: Self.length(body, hasEnd: endC != nil))
                    readPipeLabel(&link)
                    return link
                }
            }
            if let g = RX.match(#"^([<ox])?(--|==|-\.)"#, s), let open = g[0], let body = g[2] {
                let after = String(s.dropFirst(open.count))
                let kind = Self.kind(body)
                let closePattern: String
                switch kind {
                case .thick: closePattern = #"\s*(={2,})([>ox])?"#
                case .dotted: closePattern = #"\s*(\.+-)([>ox])?"#
                default: closePattern = #"\s*(-{2,})([>ox])?"#
                }
                guard let rx = RX.regex(closePattern) else { return nil }
                let ns = NSRange(after.startIndex..., in: after)
                for m in rx.matches(in: after, range: ns) {
                    guard let r = Range(m.range, in: after), let br = Range(m.range(at: 1), in: after) else { continue }
                    let close = String(after[br])
                    var endC: String?
                    if let er = Range(m.range(at: 2), in: after) { endC = String(after[er]) }
                    let text = String(after[..<r.lowerBound])
                    if text.trimmingCharacters(in: .whitespaces).isEmpty { continue }
                    var consumed = String(after[..<r.upperBound])
                    if let e = endC, e == "o" || e == "x" {
                        let next = after[r.upperBound...].first
                        if let n = next, Self.isID(n) { endC = nil; consumed.removeLast() }
                    }
                    if endC == nil && kind != .dotted && close.count < 3 { continue }
                    advance(open + consumed)
                    var link = Link(kind: kind, start: Self.marker(g[1]), end: Self.marker(endC),
                                    label: MermaidSource.label(text.trimmingCharacters(in: .whitespaces)),
                                    length: Self.length(close, hasEnd: endC != nil))
                    readPipeLabel(&link)
                    return link
                }
            }
            return nil
        }

        mutating func readPipeLabel(_ link: inout Link) {
            skipSpaces()
            guard ch() == "|" else { return }
            let start = i + 1
            var k = start
            while k < c.count, c[k] != "|" { k += 1 }
            guard k < c.count else { return }
            link.label = MermaidSource.label(String(c[start..<k]))
            i = k + 1
        }
    }

    // MARK: Build

    static func scene(_ source: String, theme: ResolvedTheme) throws -> Scene {
        let (lines, title) = MermaidSource.lines(source)
        let m = try parse(lines)
        let style = DiagramStyle(theme)
        let painter = GraphPainter(style)

        var graph = LayoutGraph()
        graph.direction = m.direction
        graph.nodeSpacing = style.nodeSpacing
        graph.rankSpacing = style.rankSpacing

        let sgIDs = Set(m.subgraphs.map(\.id))
        func nid(_ id: String) -> String { "n:" + id }
        func cid(_ id: String) -> String { "c:" + id }

        var labels: [String: NSAttributedString] = [:]
        for id in m.order {
            guard let n = m.nodes[id] else { continue }
            let label = style.nodeLabel(n.label, color: textColor(n.shape, theme))
            labels[id] = label
            let parent = n.parent.flatMap { sgIDs.contains($0) ? cid($0) : nil }
            graph.nodes.append(.init(id: nid(id), size: size(n.shape, label, style), parent: parent))
        }
        for sg in m.subgraphs {
            graph.clusters.append(.init(id: cid(sg.id), parent: sg.parent.map(cid),
                                        titleHeight: painter.clusterTitleHeight(sg.title),
                                        minWidth: painter.clusterMinWidth(sg.title)))
        }

        // Edges to a subgraph are laid out to a node inside it and cut at its border.
        func leaf(_ sg: String) -> String? {
            if let first = m.order.first(where: { m.nodes[$0]?.parent == sg }) { return first }
            for child in m.subgraphs where child.parent == sg { if let l = leaf(child.id) { return l } }
            return nil
        }
        func inside(_ node: String, _ sg: String) -> Bool {
            var p = m.nodes[node]?.parent
            while let cur = p {
                if cur == sg { return true }
                p = m.subgraphs.first { $0.id == cur }?.parent
            }
            return false
        }

        struct Routed { var index: Int; var from: String; var to: String; var fromCluster: String?; var toCluster: String? }
        var routed: [Routed] = []
        for (k, e) in m.edges.enumerated() {
            let fromC = sgIDs.contains(e.from) ? e.from : nil
            let toC = sgIDs.contains(e.to) ? e.to : nil
            let f0: String? = fromC == nil ? e.from : leaf(fromC!)
            let t0: String? = toC == nil ? e.to : leaf(toC!)
            guard let f = f0, let t = t0 else { continue }
            if let fc = fromC, inside(t, fc) { continue }
            if let tc = toC, inside(f, tc) { continue }
            routed.append(Routed(index: k, from: f, to: t, fromCluster: fromC, toCluster: toC))
            graph.edges.append(.init(id: "e\(k)", from: nid(f), to: nid(t),
                                     labelSize: painter.edgeLabelSize(e.link.label), minLength: e.link.length))
        }

        let layout = try GraphLayout.layout(graph)
        var items: [SceneItem] = []

        func depth(_ sg: Subgraph) -> Int {
            var d = 0, p = sg.parent
            while let cur = p { d += 1; p = m.subgraphs.first { $0.id == cur }?.parent }
            return d
        }
        for sg in m.subgraphs.sorted(by: { depth($0) < depth($1) }) {
            if let r = layout.clusters[cid(sg.id)] { painter.drawCluster(r, title: sg.title, into: &items) }
        }

        var labelItems: [SceneItem] = []
        for r in routed {
            let e = m.edges[r.index]
            guard e.link.kind != .invisible, var pts = layout.edges["e\(r.index)"], pts.count >= 2 else { continue }
            if r.from != r.to {
                if let fc = r.fromCluster, let rect = layout.clusters[cid(fc)] {
                    pts = GraphGeometry.trim(pts, atStart: true, to: rect)
                    if e.link.start != .none { GraphGeometry.squareEnd(&pts, atStart: true, rect: rect, length: 14) }
                } else if let n = m.nodes[r.from], let rect = layout.nodes[nid(r.from)] {
                    GraphGeometry.clip(&pts, atStart: true, kind: shapeKind(n.shape, style), rect: rect)
                    if e.link.start != .none { GraphGeometry.squareEnd(&pts, atStart: true, rect: rect, length: 14) }
                }
                if let tc = r.toCluster, let rect = layout.clusters[cid(tc)] {
                    pts = GraphGeometry.trim(pts, atStart: false, to: rect)
                    if e.link.end != .none { GraphGeometry.squareEnd(&pts, atStart: false, rect: rect, length: 14) }
                } else if let n = m.nodes[r.to], let rect = layout.nodes[nid(r.to)] {
                    GraphGeometry.clip(&pts, atStart: false, kind: shapeKind(n.shape, style), rect: rect)
                    if e.link.end != .none { GraphGeometry.squareEnd(&pts, atStart: false, rect: rect, length: 14) }
                }
            }
            let stroke: StrokeStyle
            switch e.link.kind {
            case .dotted: stroke = style.dashedEdge
            case .thick: stroke = style.thickEdge
            default: stroke = style.edgeStroke
            }
            painter.drawEdge(pts, stroke: stroke, start: e.link.start, end: e.link.end, into: &items)
            if let l = e.link.label, !l.isEmpty {
                let at = layout.edgeLabels["e\(r.index)"]
                painter.drawEdgeLabel(l, near: at, on: pts, background: painter.chipBackground(at: at, clusters: Array(layout.clusters.values)),
                                      selfLoop: r.from == r.to, into: &labelItems)
            }
        }

        for id in m.order {
            guard let n = m.nodes[id], let rect = layout.nodes[nid(id)], let label = labels[id] else { continue }
            drawNode(n, rect: rect, label: label, style: style, into: &items)
        }
        items += labelItems
        return painter.finish(items, title: title)
    }

    // MARK: Shapes

    static func isAlt(_ s: Shape) -> Bool { s == .diamond || s == .hexagon }

    static func textColor(_ s: Shape, _ theme: ResolvedTheme) -> NSColor { isAlt(s) ? theme.altText : theme.nodeText }

    static func shapeKind(_ s: Shape, _ style: DiagramStyle) -> ShapeKind {
        switch s {
        case .rect: return .roundedRect(style.cornerRadius * 0.5)
        case .rounded: return .roundedRect(style.cornerRadius * 2)
        case .stadium: return .stadium
        case .subroutine: return .subroutine
        case .cylinder: return .cylinder
        case .circle: return .circle
        case .doubleCircle: return .doubleCircle
        case .flag: return .flag
        case .diamond: return .diamond
        case .hexagon: return .hexagon
        case .leanRight: return .parallelogram
        case .leanLeft: return .parallelogramAlt
        case .trapezoid: return .trapezoid
        case .trapezoidAlt: return .trapezoidAlt
        }
    }

    static func size(_ s: Shape, _ label: NSAttributedString, _ style: DiagramStyle) -> CGSize {
        let t = style.measure(label)
        let base = style.nodeSize(for: label)
        switch s {
        case .circle, .doubleCircle:
            var d = max(ceil(hypot(t.width, t.height)) + 18, style.nodeMinSize.height + 16)
            if s == .doubleCircle { d += 10 }
            return CGSize(width: d, height: d)
        case .diamond:
            // The label box must fit inside the rhombus: tw/W + th/H <= 1.
            let w = max(ceil(t.width * 1.35 + 40), 92)
            let h = max(ceil((t.height + 6) / max(0.18, 1 - (t.width + 8) / w)), 72)
            return CGSize(width: w, height: h)
        case .hexagon:
            return CGSize(width: base.width + base.height * 0.6, height: base.height)
        case .stadium:
            return CGSize(width: base.width + base.height * 0.3, height: base.height)
        case .subroutine:
            return CGSize(width: base.width + 16, height: base.height)
        case .cylinder:
            return CGSize(width: base.width, height: base.height + 18)
        case .leanRight, .leanLeft, .trapezoid, .trapezoidAlt:
            return CGSize(width: base.width + base.height * 0.8, height: base.height)
        case .flag:
            return CGSize(width: base.width + base.height * 0.45, height: base.height)
        case .rect, .rounded:
            return base
        }
    }

    static func drawNode(_ n: Node, rect: CGRect, label: NSAttributedString, style: DiagramStyle, into items: inout [SceneItem]) {
        let theme = style.theme
        let alt = isAlt(n.shape)
        items.append(.shape(shapeKind(n.shape, style), rect: rect,
                            fill: alt ? theme.altFill : theme.nodeFill,
                            stroke: alt ? style.altStroke : style.nodeStroke, shadow: true))
        let t = style.measure(label)
        var cx = rect.midX, cy = rect.midY
        switch n.shape {
        case .cylinder: cy += 5
        case .flag: cx += rect.height * 0.12
        default: break
        }
        items.append(.text(label, rect: CGRect(x: cx - t.width / 2 - 1, y: cy - t.height / 2, width: t.width + 2, height: t.height),
                           background: nil))
    }
}
