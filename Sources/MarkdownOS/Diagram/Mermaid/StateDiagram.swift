import AppKit

/// Mermaid `stateDiagram` / `stateDiagram-v2`.
@MainActor
enum StateDiagram {
    enum Kind { case normal, start, end, choice, fork, join }

    struct State {
        var id: String
        var label: String
        var kind: Kind = .normal
        var descriptions: [String] = []
        var parent: String?
    }

    struct Transition { var from: String; var to: String; var label: String? }
    struct Note { var text: String; var target: String; var left: Bool }

    final class Model {
        var direction: LayoutGraph.Direction = .TB
        var states: [String: State] = [:]
        var order: [String] = []
        var transitions: [Transition] = []
        var notes: [Note] = []
        var stack: [String] = []

        @discardableResult
        func touch(_ raw: String, asSource: Bool) -> String {
            var name = raw.trimmingCharacters(in: .whitespaces)
            if let r = name.range(of: ":::") { name = String(name[..<r.lowerBound]) }
            let scope = stack.last
            if name == "[*]" {
                let id = (asSource ? "[*]start@" : "[*]end@") + (scope ?? "")
                if states[id] == nil {
                    states[id] = State(id: id, label: "", kind: asSource ? .start : .end, parent: scope)
                    order.append(id)
                }
                return id
            }
            if states[name] == nil {
                states[name] = State(id: name, label: name, parent: scope)
                order.append(name)
            } else if states[name]?.parent == nil, let scope, scope != name {
                states[name]?.parent = scope
            }
            return name
        }

        func isComposite(_ id: String) -> Bool { order.contains { states[$0]?.parent == id } }
    }

    static func parse(_ lines: [MermaidLine]) throws -> Model {
        let m = Model()
        var noteLines: [String]?
        var pendingNote: (String, Bool)?
        for line in lines {
            let t = line.text
            if var collected = noteLines {
                if t == "end note" {
                    if let (target, left) = pendingNote {
                        m.notes.append(Note(text: collected.joined(separator: "\n"), target: target, left: left))
                    }
                    noteLines = nil
                    pendingNote = nil
                } else {
                    collected.append(t)
                    noteLines = collected
                }
                continue
            }
            if t.hasPrefix("stateDiagram") { continue }
            if t.hasPrefix("direction ") {
                if let d = MermaidSource.direction(String(t.dropFirst(10)).trimmingCharacters(in: .whitespaces)) {
                    if m.stack.isEmpty { m.direction = d }
                }
                continue
            }
            if ["classDef ", "class ", "style ", "hide ", "scale ", "click "].contains(where: { t.hasPrefix($0) }) { continue }
            if t == "}" {
                if !m.stack.isEmpty { m.stack.removeLast() }
                continue
            }
            if t == "--" || t == "||" { continue }
            if let g = RX.match(#"^note\s+(left|right)\s+of\s+([^\s:]+)\s*(?::\s*(.*))?$"#, t), let target = g[2] {
                let id = m.touch(target, asSource: false)
                let left = g[1] == "left"
                if let text = g[3] {
                    m.notes.append(Note(text: MermaidSource.label(text), target: id, left: left))
                } else {
                    noteLines = []
                    pendingNote = (id, left)
                }
                continue
            }
            if let g = RX.match(#"^state\s+"([^"]*)"\s+as\s+([\w.\-]+)\s*(\{)?$"#, t), let id = g[2] {
                m.touch(id, asSource: false)
                m.states[id]?.label = MermaidSource.label(g[1] ?? id)
                if g[3] != nil { m.stack.append(id) }
                continue
            }
            if let g = RX.match(#"^state\s+([\w.\-]+)\s+as\s+"([^"]*)"\s*(\{)?$"#, t), let id = g[1] {
                m.touch(id, asSource: false)
                m.states[id]?.label = MermaidSource.label(g[2] ?? id)
                if g[3] != nil { m.stack.append(id) }
                continue
            }
            if let g = RX.match(#"^state\s+([\w.\-]+)\s*<<(\w+)>>$"#, t), let id = g[1] {
                m.touch(id, asSource: false)
                switch g[2]?.lowercased() {
                case "choice": m.states[id]?.kind = .choice
                case "fork": m.states[id]?.kind = .fork
                case "join": m.states[id]?.kind = .join
                default: break
                }
                continue
            }
            if let g = RX.match(#"^state\s+([\w.\-]+)\s*\{$"#, t), let id = g[1] {
                m.touch(id, asSource: false)
                m.stack.append(id)
                continue
            }
            if let g = RX.match(#"^state\s+([\w.\-]+)\s*(?::\s*(.+))?$"#, t), let id = g[1] {
                m.touch(id, asSource: false)
                if let d = g[2] { m.states[id]?.descriptions.append(MermaidSource.label(d)) }
                continue
            }
            if let g = RX.match(#"^(\S+?)\s*-->\s*([^\s:]+)\s*(?::\s*(.*))?$"#, t), let a = g[1], let b = g[2] {
                let from = m.touch(a, asSource: true)
                let to = m.touch(b, asSource: false)
                let label = g[3].map(MermaidSource.label)
                m.transitions.append(Transition(from: from, to: to, label: label?.isEmpty == true ? nil : label))
                continue
            }
            if let g = RX.match(#"^([\w.\-]+)\s*:\s*(.+)$"#, t), let id = g[1], let d = g[2] {
                m.touch(id, asSource: false)
                m.states[id]?.descriptions.append(MermaidSource.label(d))
                continue
            }
            if RX.match(#"^[\w.\-]+$"#, t) != nil { m.touch(t, asSource: false) }
        }
        if m.states.isEmpty { throw DiagramError.empty }
        return m
    }

    // MARK: Build

    static func scene(_ source: String, theme: ResolvedTheme) throws -> Scene {
        let (lines, title) = MermaidSource.lines(source)
        let m = try parse(lines)
        let style = DiagramStyle(theme)
        let painter = GraphPainter(style)
        let horizontal = m.direction == .LR || m.direction == .RL

        let composites = Set(m.order.filter(m.isComposite))
        func nid(_ id: String) -> String { "n:" + id }
        func cid(_ id: String) -> String { "c:" + id }
        func parentID(_ p: String?) -> String? { p.flatMap { composites.contains($0) ? cid($0) : nil } }

        var graph = LayoutGraph()
        graph.direction = m.direction
        graph.nodeSpacing = style.nodeSpacing
        graph.rankSpacing = style.rankSpacing

        var boxes: [String: CompartmentBox] = [:]
        var sizes: [String: CGSize] = [:]
        for id in m.order {
            guard let s = m.states[id] else { continue }
            if composites.contains(id) {
                let label = s.label
                graph.clusters.append(.init(id: cid(id), parent: parentID(s.parent),
                                            titleHeight: painter.clusterTitleHeight(label), minWidth: painter.clusterMinWidth(label)))
                continue
            }
            let size: CGSize
            switch s.kind {
            case .start: size = CGSize(width: 16, height: 16)
            case .end: size = CGSize(width: 20, height: 20)
            case .choice: size = CGSize(width: 28, height: 28)
            case .fork, .join: size = horizontal ? CGSize(width: 5, height: 60) : CGSize(width: 60, height: 5)
            case .normal:
                let b = box(s, style: style)
                boxes[id] = b
                size = b.size(style)
            }
            sizes[id] = size
            graph.nodes.append(.init(id: nid(id), size: size, parent: parentID(s.parent)))
        }

        // Transitions to a composite state are laid out to its start (or first) state and
        // cut at the composite border; transitions out of it leave from its end state.
        func representative(_ id: String, incoming: Bool) -> String? {
            let key = (incoming ? "[*]start@" : "[*]end@") + id
            if m.states[key] != nil, !composites.contains(key) { return key }
            for child in m.order where m.states[child]?.parent == id {
                if composites.contains(child) { if let r = representative(child, incoming: incoming) { return r } } else { return child }
            }
            return nil
        }
        func inside(_ node: String, _ comp: String) -> Bool {
            var p = m.states[node]?.parent
            while let cur = p { if cur == comp { return true }; p = m.states[cur]?.parent }
            return false
        }

        struct Routed { var index: Int; var from: String; var to: String; var fromC: String?; var toC: String? }
        var routed: [Routed] = []
        for (k, tr) in m.transitions.enumerated() {
            let fc = composites.contains(tr.from) ? tr.from : nil
            let tc = composites.contains(tr.to) ? tr.to : nil
            let f0: String? = fc == nil ? tr.from : representative(fc!, incoming: false)
            let t0: String? = tc == nil ? tr.to : representative(tc!, incoming: true)
            guard let f = f0, let t = t0 else { continue }
            if let fc, inside(t, fc) { continue }
            if let tc, inside(f, tc) { continue }
            routed.append(Routed(index: k, from: f, to: t, fromC: fc, toC: tc))
            graph.edges.append(.init(id: "e\(k)", from: nid(f), to: nid(t), labelSize: painter.edgeLabelSize(tr.label)))
        }
        let layout = try GraphLayout.layout(graph)
        var items: [SceneItem] = []

        func depth(_ id: String) -> Int {
            var d = 0, p = m.states[id]?.parent
            while let cur = p { d += 1; p = m.states[cur]?.parent }
            return d
        }
        for id in composites.sorted(by: { depth($0) < depth($1) }) {
            if let r = layout.clusters[cid(id)] { painter.drawCluster(r, title: m.states[id]?.label ?? id, into: &items) }
        }

        var labels: [SceneItem] = []
        for r in routed {
            let tr = m.transitions[r.index]
            guard var pts = layout.edges["e\(r.index)"], pts.count >= 2 else { continue }
            if r.from != r.to {
                if let fc = r.fromC, let rect = layout.clusters[cid(fc)] {
                    pts = GraphGeometry.trim(pts, atStart: true, to: rect)
                } else if let rect = layout.nodes[nid(r.from)] {
                    GraphGeometry.clip(&pts, atStart: true, kind: kind(m.states[r.from], style), rect: rect)
                }
                if let tc = r.toC, let rect = layout.clusters[cid(tc)] {
                    pts = GraphGeometry.trim(pts, atStart: false, to: rect)
                    GraphGeometry.squareEnd(&pts, atStart: false, rect: rect, length: 14)
                } else if let rect = layout.nodes[nid(r.to)] {
                    GraphGeometry.clip(&pts, atStart: false, kind: kind(m.states[r.to], style), rect: rect)
                    if !isPseudo(m.states[r.to]) { GraphGeometry.squareEnd(&pts, atStart: false, rect: rect, length: 14) }
                }
            }
            painter.drawEdge(pts, stroke: style.edgeStroke, into: &items)
            if let l = tr.label {
                let at = layout.edgeLabels["e\(r.index)"]
                painter.drawEdgeLabel(l, near: at, on: pts, background: painter.chipBackground(at: at, clusters: Array(layout.clusters.values)),
                                      selfLoop: r.from == r.to, into: &labels)
            }
        }

        for id in m.order where !composites.contains(id) {
            guard let s = m.states[id], let rect = layout.nodes[nid(id)] else { continue }
            switch s.kind {
            case .start:
                items.append(.shape(.filledCircle, rect: rect, fill: theme.edge, stroke: nil, shadow: false))
            case .end:
                items.append(.shape(.bullseye, rect: rect, fill: theme.background, stroke: StrokeStyle(color: theme.edge, width: 1.4), shadow: false))
            case .choice:
                items.append(.shape(.diamond, rect: rect, fill: theme.altFill, stroke: style.altStroke, shadow: true))
            case .fork, .join:
                items.append(.shape(.bar, rect: rect, fill: theme.edge, stroke: nil, shadow: false))
            case .normal:
                boxes[id]?.draw(in: rect, style: style, fill: theme.nodeFill, stroke: style.nodeStroke, into: &items)
            }
        }
        // dagre cannot keep a note on its target's rank, so notes are placed after layout.
        var occupied = Array(layout.nodes.values) + Array(layout.clusters.values)
        for note in m.notes {
            guard let target = layout.nodes[nid(note.target)] ?? layout.clusters[cid(note.target)] else { continue }
            let others = occupied.filter { !$0.contains(target) && $0 != target }
            let r = painter.placeNote(size: painter.noteSize(note.text), beside: target, left: note.left, avoiding: others)
            occupied.append(r)
            painter.drawNoteConnector(from: target, to: r, into: &items)
            painter.drawNote(note.text, in: r, into: &items)
        }
        items += labels
        return painter.finish(items, title: title)
    }

    static func isPseudo(_ s: State?) -> Bool { s?.kind == .start || s?.kind == .end || s?.kind == .choice }

    static func kind(_ s: State?, _ style: DiagramStyle) -> ShapeKind {
        switch s?.kind {
        case .start, .end: return .circle
        case .choice: return .diamond
        case .fork, .join: return .rect
        default: return .roundedRect(style.cornerRadius)
        }
    }

    static func box(_ s: State, style: DiagramStyle) -> CompartmentBox {
        let theme = style.theme
        let hasDesc = !s.descriptions.isEmpty
        let font = hasDesc ? NSFontManager.shared.convert(style.nodeFont, toHaveTrait: .boldFontMask) : style.nodeFont
        var b = CompartmentBox(title: SceneText.string(s.label, font, theme.nodeText))
        if hasDesc {
            b.sections = [s.descriptions.map { [SceneText.string($0, style.nodeSecondaryFont, theme.secondaryText, align: .left)] }]
        }
        return b
    }
}
