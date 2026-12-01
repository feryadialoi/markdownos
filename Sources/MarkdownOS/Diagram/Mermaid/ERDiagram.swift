import AppKit

/// Mermaid `erDiagram`: entities as small tables, relationships with crow's foot ends.
@MainActor
enum ERDiagram {
    struct Attribute { var type: String; var name: String; var keys: [String]; var comment: String? }

    struct Entity {
        var id: String
        var label: String
        var attributes: [Attribute] = []
    }

    struct Relationship {
        var from: String
        var to: String
        var start: Marker
        var end: Marker
        var identifying: Bool
        var label: String?
    }

    final class Model {
        var direction: LayoutGraph.Direction = .TB
        var entities: [String: Entity] = [:]
        var order: [String] = []
        var relationships: [Relationship] = []

        @discardableResult
        func touch(_ raw: String) -> String {
            var id = raw.trimmingCharacters(in: .whitespaces)
            var alias: String?
            if let g = RX.match(#"^([^\[]+)\[\s*"?([^"\]]*)"?\s*\]$"#, id), let base = g[1] {
                id = base.trimmingCharacters(in: .whitespaces)
                alias = g[2]
            }
            id = MermaidSource.unquote(id)
            if entities[id] == nil {
                entities[id] = Entity(id: id, label: id)
                order.append(id)
            }
            if let alias, !alias.isEmpty { entities[id]?.label = alias }
            return id
        }
    }

    private static let card = #"(\|o|\|\||\}o|\}\||o\||o\{|\|\{)"#
    private static let entity = #"("[^"]+"|[\w\-]+(?:\[[^\]]*\])?)"#

    static func marker(_ token: String) -> Marker {
        let many = token.contains("{") || token.contains("}")
        let zero = token.contains("o")
        switch (many, zero) {
        case (true, true): return .erZeroOrMany
        case (true, false): return .erMany
        case (false, true): return .erZeroOrOne
        case (false, false): return .erOne
        }
    }

    static func parse(_ lines: [MermaidLine]) throws -> Model {
        let m = Model()
        var current: String?
        let relPattern = "^\(entity)\\s*\(card)(--|\\.\\.)\(card)\\s*\(entity)\\s*(?::\\s*(.*))?$"
        for line in lines {
            let t = line.text
            if let id = current {
                if t == "}" { current = nil; continue }
                var body = t
                let closes = body.hasSuffix("}")
                if closes { body.removeLast() }
                if let a = attribute(body.trimmingCharacters(in: .whitespaces)) { m.entities[id]?.attributes.append(a) }
                if closes { current = nil }
                continue
            }
            if t.hasPrefix("erDiagram") { continue }
            if t.hasPrefix("direction ") {
                if let d = MermaidSource.direction(String(t.dropFirst(10)).trimmingCharacters(in: .whitespaces)) { m.direction = d }
                continue
            }
            if ["classDef ", "class ", "style "].contains(where: { t.hasPrefix($0) }) { continue }
            if let g = RX.match(relPattern, t), let a = g[1], let l = g[2], let body = g[3], let r = g[4], let b = g[5] {
                let ida = m.touch(a), idb = m.touch(b)
                let label = g[6].map { MermaidSource.label($0) }
                m.relationships.append(Relationship(from: ida, to: idb, start: marker(l), end: marker(r),
                                                    identifying: body == "--", label: label?.isEmpty == true ? nil : label))
                continue
            }
            if let g = RX.match("^\(entity)\\s*\\{\\s*(\\})?$", t), let a = g[1] {
                let id = m.touch(a)
                if g[2] == nil { current = id }
                continue
            }
            if let g = RX.match("^\(entity)$", t), let a = g[1] { m.touch(a) }
        }
        if m.entities.isEmpty { throw DiagramError.empty }
        return m
    }

    static func attribute(_ s: String) -> Attribute? {
        guard !s.isEmpty,
              let g = RX.match(#"^(\S+)\s+(\S+)((?:\s+(?:PK|FK|UK)(?:\s*,\s*(?:PK|FK|UK))*)?)\s*(?:"([^"]*)")?$"#, s),
              let type = g[1], let name = g[2] else { return nil }
        let keys = (g[3] ?? "").split(whereSeparator: { $0 == "," || $0 == " " }).map(String.init).filter { !$0.isEmpty }
        return Attribute(type: MermaidSource.generics(type), name: name, keys: keys, comment: g[4])
    }

    // MARK: Build

    static func box(_ e: Entity, style: DiagramStyle) -> CompartmentBox {
        let theme = style.theme
        let titleFont = NSFontManager.shared.convert(style.nodeFont, toHaveTrait: .boldFontMask)
        var b = CompartmentBox(title: SceneText.string(e.label, titleFont, theme.nodeText), minWidth: 130)
        let rows: [[NSAttributedString]] = e.attributes.map { a in
            var row = [
                SceneText.string(a.name, style.monoFont, theme.nodeText, align: .left),
                SceneText.string(a.type, style.monoFont, theme.secondaryText, align: .left),
                SceneText.string(a.keys.joined(separator: " "), style.monoBoldFont, theme.accent, align: .left),
            ]
            if let c = a.comment, !c.isEmpty {
                row.append(SceneText.string(c, style.nodeSecondaryFont, theme.tertiaryText, align: .left))
            }
            return row
        }
        b.sections = [rows]
        return b
    }

    static func scene(_ source: String, theme: ResolvedTheme) throws -> Scene {
        let (lines, title) = MermaidSource.lines(source)
        let m = try parse(lines)
        let style = DiagramStyle(theme)
        let painter = GraphPainter(style)

        var graph = LayoutGraph()
        graph.direction = m.direction
        graph.nodeSpacing = style.nodeSpacing + 12
        graph.rankSpacing = style.rankSpacing + 10

        var boxes: [String: CompartmentBox] = [:]
        for id in m.order {
            guard let e = m.entities[id] else { continue }
            let b = box(e, style: style)
            boxes[id] = b
            graph.nodes.append(.init(id: "n:" + id, size: b.size(style)))
        }
        for (k, r) in m.relationships.enumerated() {
            graph.edges.append(.init(id: "e\(k)", from: "n:" + r.from, to: "n:" + r.to, labelSize: painter.edgeLabelSize(r.label)))
        }

        let layout = try GraphLayout.layout(graph)
        var items: [SceneItem] = []
        var labels: [SceneItem] = []
        for (k, r) in m.relationships.enumerated() {
            guard var pts = layout.edges["e\(k)"], pts.count >= 2 else { continue }
            if r.from != r.to, let a = layout.nodes["n:" + r.from], let b = layout.nodes["n:" + r.to] {
                GraphGeometry.squareEnd(&pts, atStart: true, rect: a, length: 26)
                GraphGeometry.squareEnd(&pts, atStart: false, rect: b, length: 26)
            }
            painter.drawEdge(pts, stroke: r.identifying ? style.edgeStroke : style.dashedEdge, start: r.start, end: r.end, into: &items)
            if let l = r.label { painter.drawEdgeLabel(l, near: layout.edgeLabels["e\(k)"], on: pts, into: &labels) }
        }
        for id in m.order {
            guard let rect = layout.nodes["n:" + id], let b = boxes[id] else { continue }
            b.draw(in: rect, style: style, fill: theme.nodeFill, stroke: style.nodeStroke, into: &items)
        }
        items += labels
        return painter.finish(items, title: title)
    }
}
