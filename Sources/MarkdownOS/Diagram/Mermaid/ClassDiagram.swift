import AppKit

/// Mermaid `classDiagram`: UML class boxes with compartments and typed relations.
@MainActor
enum ClassDiagram {
    struct Klass {
        var id: String
        var name: String
        var annotation: String?
        var fields: [String] = []
        var methods: [String] = []
        var namespace: String?
    }

    struct Relation {
        var from: String
        var to: String
        var start: Marker
        var end: Marker
        var dashed: Bool
        var label: String?
        var startCard: String?
        var endCard: String?
    }

    struct Note { var text: String; var target: String? }

    final class Model {
        var direction: LayoutGraph.Direction = .TB
        var classes: [String: Klass] = [:]
        var order: [String] = []
        var relations: [Relation] = []
        var notes: [Note] = []
        var namespaces: [(id: String, parent: String?)] = []

        @discardableResult
        func touch(_ raw: String, namespace: String? = nil) -> String {
            let (id, generic) = ClassDiagram.split(raw)
            if classes[id] == nil {
                classes[id] = Klass(id: id, name: id, namespace: namespace)
                order.append(id)
            } else if classes[id]?.namespace == nil, let namespace {
                classes[id]?.namespace = namespace
            }
            if let generic { classes[id]?.name = id + "<" + MermaidSource.generics(generic) + ">" }
            return id
        }

        func addMember(_ id: String, _ raw: String) {
            let t = raw.trimmingCharacters(in: .whitespaces)
            guard !t.isEmpty else { return }
            if let g = RX.match(#"^<<(.+)>>$"#, t) {
                classes[id]?.annotation = g[1]?.trimmingCharacters(in: .whitespaces)
            } else if t.contains("(") {
                classes[id]?.methods.append(t)
            } else {
                classes[id]?.fields.append(t)
            }
        }
    }

    /// `List~T~` as id `List` and generic `T`.
    nonisolated static func split(_ raw: String) -> (String, String?) {
        let t = raw.trimmingCharacters(in: .whitespaces)
        guard let i = t.firstIndex(of: "~") else { return (t, nil) }
        var g = String(t[t.index(after: i)...])
        if g.hasSuffix("~") { g.removeLast() }
        return (String(t[..<i]), g.isEmpty ? nil : g)
    }

    private static let name = #"[\w.\-]+?(?:~[^~\s]*~)?"#

    static func parse(_ lines: [MermaidLine]) throws -> Model {
        let m = Model()
        var inClass: String?
        var nsStack: [String] = []
        for line in lines {
            let t = line.text
            if let cls = inClass {
                if t == "}" { inClass = nil; continue }
                var body = t
                var closes = false
                if body.hasSuffix("}") { body.removeLast(); closes = true }
                m.addMember(cls, body)
                if closes { inClass = nil }
                continue
            }
            if t.hasPrefix("classDiagram") { continue }
            if t.hasPrefix("direction ") {
                if let d = MermaidSource.direction(String(t.dropFirst(10)).trimmingCharacters(in: .whitespaces)) { m.direction = d }
                continue
            }
            if ["classDef ", "cssClass ", "style ", "click ", "callback ", "link ", "class \"", "hide ", "show "].contains(where: { t.hasPrefix($0) }) { continue }
            if t == "}" {
                if !nsStack.isEmpty { nsStack.removeLast() }
                continue
            }
            if let g = RX.match(#"^namespace\s+([\w.\-]+)\s*\{?$"#, t), let id = g[1] {
                m.namespaces.append((id, nsStack.last))
                nsStack.append(id)
                continue
            }
            if let g = RX.match(#"^note\s+for\s+([\w.\-]+)\s+"(.*)"$"#, t), let target = g[1] {
                m.touch(target, namespace: nsStack.last)
                m.notes.append(Note(text: MermaidSource.label(g[2] ?? ""), target: target))
                continue
            }
            if let g = RX.match(#"^note\s+"(.*)"$"#, t) {
                m.notes.append(Note(text: MermaidSource.label(g[1] ?? ""), target: nil))
                continue
            }
            if t.hasPrefix("class ") {
                classLine(String(t.dropFirst(6)), m, nsStack.last, &inClass)
                continue
            }
            if let g = RX.match(#"^<<(.+)>>\s*([\w.\-]+)$"#, t), let id = g[2] {
                m.touch(id, namespace: nsStack.last)
                m.classes[id]?.annotation = g[1]?.trimmingCharacters(in: .whitespaces)
                continue
            }
            let rel = "^(\(name))\\s*(?:\"([^\"]*)\"\\s*)?(<\\||\\*|o|<)?(--|\\.\\.)(\\|>|\\*|o|>)?\\s*(?:\"([^\"]*)\"\\s*)?(\(name))\\s*(?::\\s*(.+))?$"
            if let g = RX.match(rel, t), let a = g[1], let b = g[7], let body = g[4] {
                let ida = m.touch(a, namespace: nsStack.last)
                let idb = m.touch(b, namespace: nsStack.last)
                let left = marker(g[3]), right = marker(g[5])
                let label = g[8].map { MermaidSource.label(MermaidSource.generics($0)) }
                // The side that owns a triangle or diamond sits above the other one.
                let flip = left == .none && [.triangleOpen, .diamondFilled, .diamondOpen].contains(right)
                if flip {
                    m.relations.append(Relation(from: idb, to: ida, start: right, end: left, dashed: body == "..",
                                                label: label, startCard: g[6], endCard: g[2]))
                } else {
                    m.relations.append(Relation(from: ida, to: idb, start: left, end: right, dashed: body == "..",
                                                label: label, startCard: g[2], endCard: g[6]))
                }
                continue
            }
            if let g = RX.match("^(\(name))\\s*:\\s*(.+)$", t), let a = g[1], let member = g[2] {
                let id = m.touch(a, namespace: nsStack.last)
                m.addMember(id, member)
                continue
            }
        }
        if m.classes.isEmpty { throw DiagramError.empty }
        return m
    }

    private static func classLine(_ s: String, _ m: Model, _ ns: String?, _ inClass: inout String?) {
        guard let g = RX.match(#"^([\w.\-]+(?:~[^~]*~)?)(.*)$"#, s), let raw = g[1] else { return }
        let id = m.touch(raw, namespace: ns)
        var rest = (g[2] ?? "").trimmingCharacters(in: .whitespaces)
        if let lg = RX.match(#"\[\s*"([^"]*)"\s*\]"#, rest), let l = lg[1] {
            m.classes[id]?.name = MermaidSource.label(l)
        }
        if let ag = RX.match(#"<<(.+?)>>"#, rest), let a = ag[1] { m.classes[id]?.annotation = a }
        if let brace = rest.firstIndex(of: "{") {
            rest = String(rest[rest.index(after: brace)...]).trimmingCharacters(in: .whitespaces)
            if rest.hasSuffix("}") {
                rest.removeLast()
                for part in rest.split(separator: ";") { m.addMember(id, String(part)) }
            } else {
                if !rest.isEmpty { m.addMember(id, rest) }
                inClass = id
            }
        }
    }

    private static func marker(_ s: String?) -> Marker {
        switch s {
        case "<|", "|>": return .triangleOpen
        case "*": return .diamondFilled
        case "o": return .diamondOpen
        case "<", ">": return .openArrow
        default: return .none
        }
    }

    // MARK: Text

    static func member(_ raw: String, method: Bool, style: DiagramStyle) -> NSAttributedString {
        let theme = style.theme
        var t = MermaidSource.generics(raw.trimmingCharacters(in: .whitespaces))
        var classifier: Character?
        var returnType = ""
        if method, let close = t.lastIndex(of: ")") {
            var after = String(t[t.index(after: close)...]).trimmingCharacters(in: .whitespaces)
            if let f = after.first, f == "$" || f == "*" { classifier = f; after.removeFirst() }
            returnType = after.trimmingCharacters(in: .whitespaces)
            t = String(t[...close])
        } else if let l = t.last, l == "$" || l == "*" {
            classifier = l
            t.removeLast()
        }
        var vis = ""
        if let f = t.first, "+-#~".contains(f) { vis = String(f); t.removeFirst() }

        var font = style.monoFont
        if classifier == "*" { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
        let out = NSMutableAttributedString()
        let p = SceneText.paragraph(.left)
        func add(_ s: String, _ c: NSColor) {
            var attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: c, .paragraphStyle: p]
            if classifier == "$" { attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue }
            out.append(NSAttributedString(string: s, attributes: attrs))
        }
        if !vis.isEmpty { add(vis + " ", theme.secondaryText) }
        add(t.trimmingCharacters(in: .whitespaces), theme.nodeText)
        if !returnType.isEmpty { add(": " + returnType, theme.secondaryText) }
        return out
    }

    static func box(_ k: Klass, style: DiagramStyle) -> CompartmentBox {
        let theme = style.theme
        let titleFont = NSFontManager.shared.convert(style.nodeFont, toHaveTrait: .boldFontMask)
        var title = SceneText.string(k.name, titleFont, theme.nodeText)
        if k.annotation?.lowercased() == "abstract" {
            title = SceneText.string(k.name, NSFontManager.shared.convert(titleFont, toHaveTrait: .italicFontMask), theme.nodeText)
        }
        var box = CompartmentBox(title: title, minWidth: 120)
        if let a = k.annotation {
            box.stereotype = SceneText.string("\u{00AB}\(a)\u{00BB}", style.nodeSecondaryFont, theme.secondaryText)
        }
        box.sections = [
            k.fields.map { [member($0, method: false, style: style)] },
            k.methods.map { [member($0, method: true, style: style)] },
        ]
        return box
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
        graph.rankSpacing = style.rankSpacing + 6

        var boxes: [String: CompartmentBox] = [:]
        for id in m.order {
            guard let k = m.classes[id] else { continue }
            let b = box(k, style: style)
            boxes[id] = b
            graph.nodes.append(.init(id: "n:" + id, size: b.size(style), parent: k.namespace.map { "c:" + $0 }))
        }
        for ns in m.namespaces {
            graph.clusters.append(.init(id: "c:" + ns.id, parent: ns.parent.map { "c:" + $0 },
                                        titleHeight: painter.clusterTitleHeight(ns.id), minWidth: painter.clusterMinWidth(ns.id)))
        }
        for (k, note) in m.notes.enumerated() {
            let parent = note.target.flatMap { m.classes[$0]?.namespace }.map { "c:" + $0 }
            graph.nodes.append(.init(id: "note:\(k)", size: painter.noteSize(note.text), parent: parent))
            if let target = note.target {
                graph.edges.append(.init(id: "ne\(k)", from: "note:\(k)", to: "n:" + target))
            }
        }
        for (k, r) in m.relations.enumerated() {
            graph.edges.append(.init(id: "e\(k)", from: "n:" + r.from, to: "n:" + r.to, labelSize: painter.edgeLabelSize(r.label)))
        }

        let layout = try GraphLayout.layout(graph)
        var items: [SceneItem] = []
        var depth: [String: Int] = [:]
        for ns in m.namespaces { depth[ns.id] = (ns.parent.flatMap { depth[$0] } ?? -1) + 1 }
        for ns in m.namespaces.sorted(by: { depth[$0.id, default: 0] < depth[$1.id, default: 0] }) {
            if let r = layout.clusters["c:" + ns.id] { painter.drawCluster(r, title: ns.id, into: &items) }
        }

        var labels: [SceneItem] = []
        var cards: [([CGPoint], String?, String?)] = []
        for (k, note) in m.notes.enumerated() where note.target != nil {
            guard let pts = layout.edges["ne\(k)"] else { continue }
            painter.drawEdge(pts, stroke: StrokeStyle(color: theme.noteStroke, width: 1, dash: [3, 3]), end: .none, into: &items)
        }
        for (k, r) in m.relations.enumerated() {
            guard var pts = layout.edges["e\(k)"], pts.count >= 2 else { continue }
            if r.from != r.to, let a = layout.nodes["n:" + r.from], let b = layout.nodes["n:" + r.to] {
                if r.start != .none { GraphGeometry.squareEnd(&pts, atStart: true, rect: a, length: 18) }
                if r.end != .none { GraphGeometry.squareEnd(&pts, atStart: false, rect: b, length: 18) }
            }
            painter.drawEdge(pts, stroke: r.dashed ? style.dashedEdge : style.edgeStroke, start: r.start, end: r.end, into: &items)
            if let l = r.label, !l.isEmpty {
                painter.drawEdgeLabel(l, near: layout.edgeLabels["e\(k)"], on: pts, selfLoop: r.from == r.to, into: &labels)
            }
            if r.from != r.to { cards.append((pts, r.startCard, r.endCard)) }
        }
        var taken: [CGRect] = labels.compactMap { if case let .text(_, rect, _) = $0 { return rect.insetBy(dx: -4, dy: -2) } else { return nil } }
        taken += Array(layout.nodes.values)
        for (pts, a, b) in cards {
            if let a { painter.drawEndLabel(a, on: pts, atStart: true, avoiding: &taken, into: &labels) }
            if let b { painter.drawEndLabel(b, on: pts, atStart: false, avoiding: &taken, into: &labels) }
        }
        for id in m.order {
            guard let rect = layout.nodes["n:" + id], let b = boxes[id] else { continue }
            b.draw(in: rect, style: style, fill: theme.nodeFill, stroke: style.nodeStroke, into: &items)
        }
        for (k, note) in m.notes.enumerated() {
            if let r = layout.nodes["note:\(k)"] { painter.drawNote(note.text, in: r, into: &items) }
        }
        items += labels
        return painter.finish(items, title: title)
    }
}
