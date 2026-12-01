import AppKit

/// Mermaid `architecture-beta`: services as icon tiles, groups as clusters, and edges that
/// leave and enter the sides the source names. Sides drive a small grid layout, so
/// `a:R -- L:b` puts b to the right of a.
@MainActor
enum ArchitectureDiagram {
    struct Node { var id: String; var icon: String?; var title: String; var parent: String?; var junction: Bool }
    struct Group { var id: String; var icon: String?; var title: String; var parent: String? }
    struct Edge {
        var from: String, fromSide: Character, fromGroup: Bool
        var to: String, toSide: Character, toGroup: Bool
        var startArrow: Bool, endArrow: Bool, label: String
    }

    private static let declRegex = try! NSRegularExpression(
        pattern: #"^(group|service|junction)\s+([\w.-]+)\s*(?:\(([^)]*)\))?\s*(?:\[([^\]]*)\])?\s*(?:in\s+([\w.-]+))?\s*$"#)
    private static let edgeRegex = try! NSRegularExpression(
        pattern: #"^([\w.-]+)(\{group\})?\s*:\s*([LRTB])\s*(<)?-(?:\[([^\]]*)\])?-(>)?\s*([LRTB])\s*:\s*([\w.-]+)(\{group\})?\s*$"#)

    static func scene(_ source: String, theme: ResolvedTheme) throws -> Scene {
        var nodes: [Node] = []
        var groups: [Group] = []
        var edges: [Edge] = []
        var title = ""

        for (n, raw) in source.components(separatedBy: .newlines).enumerated() {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if let c = line.range(of: "%%") { line = String(line[..<c.lowerBound]).trimmingCharacters(in: .whitespaces) }
            if line.isEmpty || line.hasPrefix("architecture") || line.hasPrefix("acc") { continue }
            if line.lowercased().hasPrefix("title") {
                title = String(line.dropFirst(5)).trimmingCharacters(in: CharacterSet(charactersIn: " :"))
                continue
            }
            let ns = line as NSString
            let range = NSRange(location: 0, length: ns.length)
            func g(_ m: NSTextCheckingResult, _ i: Int) -> String? {
                m.range(at: i).location == NSNotFound ? nil : ns.substring(with: m.range(at: i))
            }
            if let m = declRegex.firstMatch(in: line, range: range) {
                let kind = g(m, 1)!, id = g(m, 2)!
                let label = g(m, 4).map(SeqParser.clean) ?? (kind == "junction" ? "" : id)
                if kind == "group" {
                    groups.append(Group(id: id, icon: g(m, 3), title: label, parent: g(m, 5)))
                } else {
                    nodes.append(Node(id: id, icon: g(m, 3), title: label, parent: g(m, 5), junction: kind == "junction"))
                }
            } else if let m = edgeRegex.firstMatch(in: line, range: range) {
                edges.append(Edge(from: g(m, 1)!, fromSide: Character(g(m, 3)!), fromGroup: g(m, 2) != nil,
                                  to: g(m, 8)!, toSide: Character(g(m, 7)!), toGroup: g(m, 9) != nil,
                                  startArrow: g(m, 4) != nil, endArrow: g(m, 6) != nil, label: g(m, 5) ?? ""))
            } else {
                throw DiagramError.syntax(line: n + 1, message: "cannot read '\(line)'")
            }
        }
        guard !nodes.isEmpty else { throw DiagramError.empty }
        var layout = ArchLayout(nodes: nodes, groups: groups, edges: edges, style: DiagramStyle(theme))
        return try layout.run(title: title)
    }
}

@MainActor
private struct ArchLayout {
    typealias Node = ArchitectureDiagram.Node
    typealias Group = ArchitectureDiagram.Group
    typealias Edge = ArchitectureDiagram.Edge

    let nodes: [Node]
    let groups: [Group]
    let edges: [Edge]
    let style: DiagramStyle
    var theme: ResolvedTheme { style.theme }

    let tile: CGFloat = 64
    let glyph: CGFloat = 32
    let titleGap: CGFloat = 8
    let groupPad: CGFloat = 18
    let groupTitle: CGFloat = 30

    var cell: [String: (x: Int, y: Int)] = [:]

    init(nodes: [Node], groups: [Group], edges: [Edge], style: DiagramStyle) {
        self.nodes = nodes; self.groups = groups; self.edges = edges; self.style = style
    }

    static func dir(_ s: Character) -> (Int, Int) {
        switch s {
        case "L": return (-1, 0)
        case "R": return (1, 0)
        case "T": return (0, -1)
        default: return (0, 1)
        }
    }

    func groupOf(_ id: String) -> String? { nodes.first { $0.id == id }?.parent }

    func members(_ group: String) -> [String] {
        var out: [String] = []
        for n in nodes where n.parent == group { out.append(n.id) }
        for c in groups where c.parent == group { out += members(c.id) }
        return out
    }

    // MARK: Grid

    mutating func place() {
        var adj: [String: [(String, (Int, Int), Bool)]] = [:]
        for e in edges {
            let a = ArchLayout.dir(e.fromSide), b = ArchLayout.dir(e.toSide)
            var o = (max(-1, min(1, a.0 - b.0)), max(-1, min(1, a.1 - b.1)))
            if o == (0, 0) { o = (0, 1) }
            adj[e.from, default: []].append((e.to, o, e.fromGroup))
            adj[e.to, default: []].append((e.from, (-o.0, -o.1), e.toGroup))
        }
        var occupied = Set<[Int]>()
        func put(_ id: String, _ p: (Int, Int), step: (Int, Int)) {
            var q = p
            var guardCount = 0
            while occupied.contains([q.0, q.1]) && guardCount < 200 {
                q = (q.0 + step.0, q.1 + step.1); guardCount += 1
            }
            cell[id] = (q.0, q.1)
            occupied.insert([q.0, q.1])
        }
        for start in nodes.map(\.id) where cell[start] == nil {
            let maxX = cell.values.map(\.x).max().map { $0 + 1 } ?? 0
            put(start, (maxX, 0), step: (0, 1))
            var queue = [start]
            while !queue.isEmpty {
                let cur = queue.removeFirst()
                guard let c = cell[cur] else { continue }
                for (next, o, wholeGroup) in adj[cur] ?? [] where cell[next] == nil && nodes.contains(where: { $0.id == next }) {
                    var base = (c.x, c.y)
                    if wholeGroup, let gid = groupOf(cur) {
                        for m in members(gid) {
                            guard let mc = cell[m] else { continue }
                            if o.0 > 0 { base.0 = max(base.0, mc.x) } else if o.0 < 0 { base.0 = min(base.0, mc.x) }
                            if o.1 > 0 { base.1 = max(base.1, mc.y) } else if o.1 < 0 { base.1 = min(base.1, mc.y) }
                        }
                    }
                    put(next, (base.0 + o.0, base.1 + o.1), step: o)
                    queue.append(next)
                }
            }
        }
        let minX = cell.values.map(\.x).min() ?? 0, minY = cell.values.map(\.y).min() ?? 0
        for k in cell.keys { cell[k] = (cell[k]!.x - minX, cell[k]!.y - minY) }
    }

    // MARK: Run

    mutating func run(title: String) throws -> Scene {
        place()
        let cols = (cell.values.map(\.x).max() ?? 0) + 1
        let rows = (cell.values.map(\.y).max() ?? 0) + 1

        var titles: [String: (NSAttributedString, CGSize)] = [:]
        var colW = Array(repeating: tile, count: cols)
        var rowH = Array(repeating: tile, count: rows)
        for n in nodes {
            guard let c = cell[n.id] else { continue }
            if n.junction { continue }
            let t = SceneText.string(n.title, style.nodeFont, theme.text)
            let s = SceneText.measure(t, maxWidth: 140)
            titles[n.id] = (t, s)
            colW[c.x] = max(colW[c.x], s.width + 8)
            rowH[c.y] = max(rowH[c.y], tile + (n.title.isEmpty ? 0 : titleGap + s.height))
        }

        // Gaps grow with the group borders that fall between two columns or rows.
        var spans: [String: (x0: Int, x1: Int, y0: Int, y1: Int)] = [:]
        for g in groups {
            let cs = members(g.id).compactMap { cell[$0] }
            guard !cs.isEmpty else { continue }
            spans[g.id] = (cs.map(\.x).min()!, cs.map(\.x).max()!, cs.map(\.y).min()!, cs.map(\.y).max()!)
        }
        var xs: [CGFloat] = [0], ys: [CGFloat] = [0]
        for c in 0..<cols {
            if c > 0 {
                let ends = spans.values.filter { $0.x1 == c - 1 }.count + spans.values.filter { $0.x0 == c }.count
                xs.append(xs[c - 1] + colW[c - 1] + 52 + CGFloat(ends) * (groupPad + 4))
            }
        }
        for r in 0..<rows {
            if r > 0 {
                let ends = spans.values.filter { $0.y1 == r - 1 }.count
                let starts = spans.values.filter { $0.y0 == r }.count
                ys.append(ys[r - 1] + rowH[r - 1] + 48 + CGFloat(ends) * (groupPad + 4) + CGFloat(starts) * (groupPad + groupTitle + 4))
            }
        }

        var tileRect: [String: CGRect] = [:]
        var contentRect: [String: CGRect] = [:]
        for n in nodes {
            guard let c = cell[n.id] else { continue }
            let cx = xs[c.x] + colW[c.x] / 2
            if n.junction {
                let p = CGRect(x: cx, y: ys[c.y] + tile / 2, width: 0, height: 0)
                tileRect[n.id] = p; contentRect[n.id] = p
                continue
            }
            let r = CGRect(x: cx - tile / 2, y: ys[c.y], width: tile, height: tile)
            tileRect[n.id] = r
            let ts = titles[n.id]?.1 ?? .zero
            contentRect[n.id] = r.union(CGRect(x: cx - ts.width / 2, y: r.maxY + titleGap, width: ts.width, height: ts.height))
        }

        // Group rects, innermost first.
        var groupRect: [String: CGRect] = [:]
        var groupTitles: [String: NSAttributedString] = [:]
        func rect(_ g: Group) -> CGRect? {
            if let r = groupRect[g.id] { return r }
            var box = CGRect.null
            for n in nodes where n.parent == g.id { if let r = contentRect[n.id] { box = box.union(r) } }
            for c in groups where c.parent == g.id { if let r = rect(c) { box = box.union(r) } }
            guard !box.isNull else { return nil }
            var r = box.insetBy(dx: -groupPad, dy: -groupPad)
            r.origin.y -= groupTitle
            r.size.height += groupTitle
            let t = SceneText.string(g.title, style.clusterTitleFont, theme.text, align: .left)
            groupTitles[g.id] = t
            let need = SceneText.measure(t).width + 24 + (g.icon == nil ? 0 : 22)
            if r.width < need { r.origin.x -= (need - r.width) / 2; r.size.width = need }
            groupRect[g.id] = r
            return r
        }
        for g in groups { _ = rect(g) }

        var scene = Scene(background: theme.background)
        var groupLabels = Scene(background: theme.background)
        func depth(_ g: Group) -> Int {
            var d = 0, p = g.parent
            while let cur = p { d += 1; p = groups.first { $0.id == cur }?.parent }
            return d
        }
        for g in groups.sorted(by: { depth($0) < depth($1) }) {
            guard let r = groupRect[g.id] else { continue }
            scene.add(.shape(.roundedRect(style.clusterRadius + 2), rect: r, fill: theme.clusterFill, stroke: style.clusterStroke, shadow: false))
            var x = r.minX + 12
            let t = groupTitles[g.id]!
            let ts = SceneText.measure(t)
            if let icon = g.icon.flatMap(TechIcons.named) ?? (g.icon != nil ? TechIcon(glyph: .service, label: nil) : nil) {
                let ir = CGRect(x: x, y: r.minY + 10 + ts.height / 2 - 8, width: 16, height: 16)
                groupLabels.add(.shape(.roundedRect(4), rect: ir.insetBy(dx: -4, dy: -3), fill: theme.clusterFill, stroke: nil, shadow: false))
                groupLabels.items += icon.items(in: ir, color: theme.secondaryText, lineWidth: 1.3)
                x += 22
            }
            groupLabels.add(.text(t, rect: CGRect(x: x, y: r.minY + 10, width: ts.width + 1, height: ts.height), background: theme.clusterFill))
        }

        // Edges.
        var labels: [SceneItem] = []
        for e in edges {
            guard let a = anchor(e.from, e.fromSide, e.fromGroup, tileRect, contentRect, groupRect),
                  let b = anchor(e.to, e.toSide, e.toGroup, tileRect, contentRect, groupRect) else { continue }
            let pts = route(a, e.fromSide, b, e.toSide)
            scene.add(.line(points: rounded(pts), curved: true, stroke: style.edgeStroke,
                            start: e.startArrow ? .arrow : .none, end: e.endArrow ? .arrow : .none))
            if !e.label.isEmpty {
                var best = (pts[0], pts[1])
                for i in 0..<(pts.count - 1) where hypot(pts[i + 1].x - pts[i].x, pts[i + 1].y - pts[i].y) > hypot(best.1.x - best.0.x, best.1.y - best.0.y) {
                    best = (pts[i], pts[i + 1])
                }
                let m = CGPoint(x: (best.0.x + best.1.x) / 2, y: (best.0.y + best.1.y) / 2)
                let t = style.edgeLabel(e.label)
                let s = SceneText.measure(t, maxWidth: 160)
                let inside = groups.contains { groupRect[$0.id]?.contains(m) ?? false }
                labels.append(.text(t, rect: CGRect(x: m.x - s.width / 2, y: m.y - s.height / 2, width: s.width + 1, height: s.height),
                                    background: inside ? theme.clusterFill : style.edgeLabelBackground))
            }
        }

        scene.items += groupLabels.items

        // Tiles.
        for n in nodes where !n.junction {
            guard let r = tileRect[n.id] else { continue }
            scene.add(.shape(.roundedRect(style.clusterRadius + 4), rect: r, fill: theme.nodeFill, stroke: style.nodeStroke, shadow: true))
            let icon = n.icon.flatMap(TechIcons.named) ?? TechIcons.resolve(n.title) ?? TechIcon(glyph: .service, label: nil)
            scene.items += icon.items(in: CGRect(x: r.midX - glyph / 2, y: r.midY - glyph / 2, width: glyph, height: glyph),
                                      color: theme.accent, lineWidth: 1.6)
            if let (t, s) = titles[n.id], !n.title.isEmpty {
                scene.add(.text(t, rect: CGRect(x: r.midX - s.width / 2 - 1, y: r.maxY + titleGap, width: s.width + 2, height: s.height), background: nil))
            }
        }
        for n in nodes where n.junction {
            if let r = tileRect[n.id] {
                scene.add(.shape(.circle, rect: CGRect(x: r.midX - 3, y: r.midY - 3, width: 6, height: 6), fill: theme.edge, stroke: nil, shadow: false))
            }
        }
        scene.items += labels
        style.finish(&scene, contentBounds: SceneBounds.of(scene.items), titleText: title.isEmpty ? nil : title)
        return scene
    }

    // MARK: Edges

    func anchor(_ id: String, _ side: Character, _ toGroup: Bool, _ tiles: [String: CGRect], _ content: [String: CGRect],
                _ groupRect: [String: CGRect]) -> CGPoint? {
        guard let t = tiles[id], let c = content[id] else {
            if let g = groupRect[id] { return sidePoint(g, side, near: CGPoint(x: g.midX, y: g.midY)) }
            return nil
        }
        if toGroup, let gid = groupOf(id), let g = groupRect[gid] {
            return sidePoint(g, side, near: CGPoint(x: t.midX, y: t.midY))
        }
        if t.width == 0 { return CGPoint(x: t.midX, y: t.midY) }
        switch side {
        case "L": return CGPoint(x: t.minX, y: t.midY)
        case "R": return CGPoint(x: t.maxX, y: t.midY)
        case "T": return CGPoint(x: t.midX, y: t.minY)
        default: return CGPoint(x: t.midX, y: c.maxY + 4)
        }
    }

    func sidePoint(_ g: CGRect, _ side: Character, near p: CGPoint) -> CGPoint {
        switch side {
        case "L": return CGPoint(x: g.minX, y: min(max(p.y, g.minY + 12), g.maxY - 12))
        case "R": return CGPoint(x: g.maxX, y: min(max(p.y, g.minY + 12), g.maxY - 12))
        case "T": return CGPoint(x: min(max(p.x, g.minX + 12), g.maxX - 12), y: g.minY)
        default: return CGPoint(x: min(max(p.x, g.minX + 12), g.maxX - 12), y: g.maxY)
        }
    }

    func route(_ a: CGPoint, _ sa: Character, _ b: CGPoint, _ sb: Character) -> [CGPoint] {
        let ha = sa == "L" || sa == "R", hb = sb == "L" || sb == "R"
        if ha && hb {
            if abs(a.y - b.y) < 1 { return [a, b] }
            let mx = (a.x + b.x) / 2
            return [a, CGPoint(x: mx, y: a.y), CGPoint(x: mx, y: b.y), b]
        }
        if !ha && !hb {
            if abs(a.x - b.x) < 1 { return [a, b] }
            let my = (a.y + b.y) / 2
            return [a, CGPoint(x: a.x, y: my), CGPoint(x: b.x, y: my), b]
        }
        return ha ? [a, CGPoint(x: b.x, y: a.y), b] : [a, CGPoint(x: a.x, y: b.y), b]
    }

    /// Adds points around each corner so the smoothed line turns with a small radius.
    func rounded(_ pts: [CGPoint]) -> [CGPoint] {
        guard pts.count > 2 else { return pts }
        var out = [pts[0]]
        for i in 1..<(pts.count - 1) {
            let p = pts[i], a = pts[i - 1], b = pts[i + 1]
            let la = hypot(p.x - a.x, p.y - a.y), lb = hypot(b.x - p.x, b.y - p.y)
            let r = min(10, la / 2, lb / 2)
            guard la > 0, lb > 0 else { continue }
            out.append(CGPoint(x: p.x + (a.x - p.x) / la * r, y: p.y + (a.y - p.y) / la * r))
            out.append(p)
            out.append(CGPoint(x: p.x + (b.x - p.x) / lb * r, y: p.y + (b.y - p.y) / lb * r))
        }
        out.append(pts[pts.count - 1])
        return out
    }
}
