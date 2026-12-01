import AppKit

/// Native Mermaid sequence diagram: own parser and column layout, drawn with the theme.
@MainActor
enum SequenceDiagram {
    static func scene(_ source: String, theme: ResolvedTheme) throws -> Scene {
        let model = try SeqParser.parse(source)
        guard !model.participants.isEmpty else { throw DiagramError.empty }
        var layout = SeqLayout(model: model, style: DiagramStyle(theme))
        return layout.run()
    }
}

// MARK: - Model

struct SeqModel {
    struct Participant { var id: String; var label: String; var actor: Bool; var box: Int? }
    struct Box { var label: String }
    enum Head { case none, arrow, open, cross }
    enum NotePlace { case left, right, over }

    enum Event {
        case message(from: String, to: String, text: String, dashed: Bool, head: Head, both: Bool, activate: Bool, deactivate: Bool)
        case note(NotePlace, [String], String)
        case activate(String)
        case deactivate(String)
        case frameStart(kind: String, label: String)
        case frameSection(kind: String, label: String)
        case rectStart
        case end
        case autonumber(start: Int, step: Int, on: Bool)
    }

    var title = ""
    var participants: [Participant] = []
    var boxes: [Box] = []
    var events: [Event] = []

    func index(_ id: String) -> Int? { participants.firstIndex { $0.id == id } }
}

enum SeqParser {
    private static let arrows = ["<<-->>", "<<->>", "-->>", "->>", "-->", "->", "--x", "-x", "--)", "-)"]

    static func clean(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespaces)
        for br in ["<br/>", "<br />", "<BR>", "<br>"] { t = t.replacingOccurrences(of: br, with: "\n") }
        if t.count >= 2, t.hasPrefix("\""), t.hasSuffix("\"") { t = String(t.dropFirst().dropLast()) }
        return t
    }

    static func parse(_ source: String) throws -> SeqModel {
        var m = SeqModel()
        var blocks: [String] = []   // "frame", "rect", "box"
        var currentBox: Int?

        func ensure(_ id: String) {
            if m.index(id) == nil { m.participants.append(.init(id: id, label: id, actor: false, box: currentBox)) }
        }

        for (n, raw) in source.components(separatedBy: .newlines).enumerated() {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if let c = line.range(of: "%%") { line = String(line[..<c.lowerBound]).trimmingCharacters(in: .whitespaces) }
            if line.hasSuffix(";") { line.removeLast() }
            if line.isEmpty || line.hasPrefix("sequenceDiagram") { continue }
            let lower = line.lowercased()
            let word = String(lower.prefix { !$0.isWhitespace && $0 != ":" })
            let rest = String(line.dropFirst(word.count)).trimmingCharacters(in: .whitespaces)

            switch word {
            case "title":
                m.title = clean(rest.hasPrefix(":") ? String(rest.dropFirst()) : rest)
                continue
            case "autonumber":
                let parts = rest.split(separator: " ").map(String.init)
                if parts.first == "off" { m.events.append(.autonumber(start: 1, step: 1, on: false)) } else {
                    m.events.append(.autonumber(start: parts.first.flatMap(Int.init) ?? 1,
                                                step: parts.count > 1 ? Int(parts[1]) ?? 1 : 1, on: true))
                }
                continue
            case "participant", "actor", "create":
                var decl = rest
                var actor = word == "actor"
                if word == "create" {
                    let w2 = decl.prefix { !$0.isWhitespace }.lowercased()
                    actor = w2 == "actor"
                    decl = String(decl.dropFirst(w2.count)).trimmingCharacters(in: .whitespaces)
                }
                if let at = decl.range(of: "@{") {
                    if decl[at.lowerBound...].contains("actor") { actor = true }
                    decl = String(decl[..<at.lowerBound])
                }
                var id = decl, label = decl
                if let r = decl.range(of: " as ", options: .caseInsensitive) {
                    id = String(decl[..<r.lowerBound]); label = String(decl[r.upperBound...])
                }
                id = clean(id); label = clean(label)
                guard !id.isEmpty else { continue }
                if let i = m.index(id) {
                    m.participants[i].label = label
                    m.participants[i].actor = actor
                } else {
                    m.participants.append(.init(id: id, label: label, actor: actor, box: currentBox))
                }
                continue
            case "destroy", "links", "link", "properties", "details":
                continue
            case "box":
                var label = rest
                let first = rest.prefix { !$0.isWhitespace }.lowercased()
                if first.hasPrefix("rgb") || first.hasPrefix("#") || first.hasPrefix("hsl") {
                    if let close = rest.firstIndex(of: ")"), first.hasPrefix("rgb") || first.hasPrefix("hsl") {
                        label = String(rest[rest.index(after: close)...])
                    } else { label = String(rest.dropFirst(first.count)) }
                } else if cssColors.contains(first) {
                    label = String(rest.dropFirst(first.count))
                }
                m.boxes.append(.init(label: clean(label)))
                currentBox = m.boxes.count - 1
                blocks.append("box")
                continue
            case "activate":
                ensure(clean(rest)); m.events.append(.activate(clean(rest))); continue
            case "deactivate":
                ensure(clean(rest)); m.events.append(.deactivate(clean(rest))); continue
            case "loop", "alt", "opt", "par", "critical", "break", "par_over":
                blocks.append("frame")
                m.events.append(.frameStart(kind: word == "par_over" ? "par" : word, label: clean(rest)))
                continue
            case "else", "and", "option":
                m.events.append(.frameSection(kind: word, label: clean(rest)))
                continue
            case "rect":
                blocks.append("rect")
                m.events.append(.rectStart)
                continue
            case "end":
                let b = blocks.popLast()
                if b == "box" { currentBox = nil } else if b != nil { m.events.append(.end) }
                continue
            case "note":
                guard let colon = rest.firstIndex(of: ":") else { throw DiagramError.syntax(line: n + 1, message: "note needs ': text'") }
                let where_ = rest[..<colon].trimmingCharacters(in: .whitespaces)
                let text = clean(String(rest[rest.index(after: colon)...]))
                let wl = where_.lowercased()
                var place = SeqModel.NotePlace.over
                var targets = ""
                if wl.hasPrefix("left of") { place = .left; targets = String(where_.dropFirst(7)) }
                else if wl.hasPrefix("right of") { place = .right; targets = String(where_.dropFirst(8)) }
                else if wl.hasPrefix("over") { targets = String(where_.dropFirst(4)) }
                else { throw DiagramError.syntax(line: n + 1, message: "unknown note position '\(where_)'") }
                let ids = targets.split(separator: ",").map { clean(String($0)) }.filter { !$0.isEmpty }
                guard !ids.isEmpty else { throw DiagramError.syntax(line: n + 1, message: "note needs a participant") }
                ids.forEach(ensure)
                m.events.append(.note(place, ids, text))
                continue
            default:
                break
            }

            if let msg = parseMessage(line) {
                ensure(msg.from); ensure(msg.to)
                m.events.append(msg.event)
                continue
            }
            throw DiagramError.syntax(line: n + 1, message: "cannot read '\(line)'")
        }
        return m
    }

    private static func parseMessage(_ line: String) -> (from: String, to: String, event: SeqModel.Event)? {
        let chars = Array(line)
        for i in 1..<max(chars.count, 1) {
            let tail = String(chars[i...])
            guard let arrow = arrows.first(where: { tail.hasPrefix($0) }) else { continue }
            let from = clean(String(chars[..<i]))
            var rhs = String(tail.dropFirst(arrow.count)).trimmingCharacters(in: .whitespaces)
            var activate = false, deactivate = false
            if rhs.hasPrefix("+") { activate = true; rhs.removeFirst() } else if rhs.hasPrefix("-") { deactivate = true; rhs.removeFirst() }
            var to = rhs, text = ""
            if let colon = rhs.firstIndex(of: ":") {
                to = String(rhs[..<colon]); text = String(rhs[rhs.index(after: colon)...])
            }
            to = clean(to)
            guard !from.isEmpty, !to.isEmpty else { return nil }
            let dashed = arrow.contains("--")
            let head: SeqModel.Head
            if arrow.hasSuffix(">>") { head = .arrow } else if arrow.hasSuffix("x") { head = .cross }
            else if arrow.hasSuffix(")") { head = .open } else { head = .none }
            return (from, to, .message(from: from, to: to, text: clean(text), dashed: dashed, head: head,
                                       both: arrow.hasPrefix("<<"), activate: activate, deactivate: deactivate))
        }
        return nil
    }

    private static let cssColors: Set<String> = [
        "transparent", "aqua", "aquamarine", "azure", "beige", "black", "blue", "brown", "coral", "cyan", "gold",
        "gray", "grey", "green", "indigo", "ivory", "khaki", "lavender", "lightblue", "lightgray", "lightgrey",
        "lightgreen", "lightyellow", "lime", "linen", "magenta", "maroon", "navy", "olive", "orange", "orchid",
        "pink", "plum", "purple", "red", "salmon", "silver", "skyblue", "tan", "teal", "thistle", "tomato",
        "turquoise", "violet", "wheat", "white", "whitesmoke", "yellow",
    ]
}

// MARK: - Layout

@MainActor
struct SeqLayout {
    let model: SeqModel
    let style: DiagramStyle
    var theme: ResolvedTheme { style.theme }

    // Metrics
    let barWidth: CGFloat = 10
    let barStep: CGFloat = 5
    let messageGap: CGFloat = 20
    let labelGap: CGFloat = 6
    let tabHeight: CGFloat = 22
    let maxText: CGFloat = 300
    let noteMax: CGFloat = 220
    let selfLoopWidth: CGFloat = 34
    let selfLoopHeight: CGFloat = 22

    var centers: [CGFloat] = []
    var headerSizes: [CGSize] = []
    var headerHeight: CGFloat = 0
    var headerTop: CGFloat = 0

    // Layers, drawn back to front.
    var tints: [SceneItem] = []
    var lifelines: [SceneItem] = []
    var frames: [SceneItem] = []
    var frameLabels: [SceneItem] = []
    var boxRanges: [ClosedRange<CGFloat>] = []
    var bars: [SceneItem] = []
    var messages: [SceneItem] = []
    var notes: [SceneItem] = []
    var headers: [SceneItem] = []

    struct Block {
        var isRect: Bool
        var kind: String
        var label: String
        var top: CGFloat
        var sections: [(y: CGFloat, label: String)] = []
        var content: ClosedRange<CGFloat>?
        var children: ClosedRange<CGFloat>?
        var depth: Int
    }
    var blocks: [Block] = []
    var active: [[CGFloat]] = []

    init(model: SeqModel, style: DiagramStyle) {
        self.model = model
        self.style = style
        active = Array(repeating: [], count: model.participants.count)
    }

    // MARK: Text

    func messageText(_ s: String) -> NSAttributedString { SceneText.string(s, style.edgeLabelFont, theme.text) }
    func noteText(_ s: String) -> NSAttributedString { SceneText.string(s, style.edgeLabelFont, theme.text, align: .left) }
    func headerText(_ p: SeqModel.Participant) -> NSAttributedString {
        SceneText.string(p.label, style.nodeFont, p.actor ? theme.text : theme.nodeText)
    }
    func measure(_ s: NSAttributedString, _ max: CGFloat) -> CGSize { SceneText.measure(s, maxWidth: max) }

    var numberFont: NSFont { NSFont.systemFont(ofSize: style.edgeLabelFont.pointSize - 1.5, weight: .bold) }

    // MARK: Columns

    let actorFigure: CGFloat = 38

    mutating func measureHeaders() {
        for p in model.participants {
            let t = measure(headerText(p), style.maxLabelWidth)
            if p.actor {
                headerSizes.append(CGSize(width: max(t.width, 44), height: actorFigure + 6 + t.height))
            } else {
                headerSizes.append(CGSize(width: max(t.width + style.nodePadding.width * 2, 96),
                                          height: max(t.height + style.nodePadding.height * 2, style.nodeMinSize.height)))
            }
        }
        headerHeight = headerSizes.map(\.height).max() ?? 0
        headerTop = model.boxes.isEmpty ? 0 : 30
    }

    mutating func computeColumns() {
        let n = model.participants.count
        var gaps: [CGFloat] = (0..<max(n - 1, 0)).map { i in
            max(headerSizes[i].width / 2 + headerSizes[i + 1].width / 2 + 40, 150)
        }
        var spans: [(Int, Int, CGFloat)] = []
        var numbered = false
        for e in model.events {
            switch e {
            case let .autonumber(_, _, on): numbered = on
            case let .message(from, to, text, _, _, _, _, _):
                guard let a = model.index(from), let b = model.index(to) else { continue }
                let w = text.isEmpty ? 0 : measure(messageText(text), maxText).width
                if a == b {
                    if a < n - 1 { spans.append((a, a + 1, selfLoopWidth + 16 + w + 24 + (numbered ? 14 : 0))) }
                } else {
                    spans.append((min(a, b), max(a, b), w + 40 + (numbered ? 28 : 0)))
                }
            case let .note(place, ids, text):
                let w = measure(noteText(text), noteMax).width + 24
                guard let a = model.index(ids[0]) else { continue }
                switch place {
                case .left: if a > 0 { spans.append((a - 1, a, w + 30 + headerSizes[a - 1].width / 4)) }
                case .right: if a < n - 1 { spans.append((a, a + 1, w + 30 + headerSizes[a + 1].width / 4)) }
                case .over:
                    if ids.count > 1, let b = model.index(ids[ids.count - 1]), a != b {
                        spans.append((min(a, b), max(a, b), w - 60))
                    }
                }
            default: break
            }
        }
        for (a, b, need) in spans.sorted(by: { ($0.1 - $0.0) < ($1.1 - $1.0) }) {
            let have = gaps[a..<b].reduce(0, +)
            if have < need {
                let extra = (need - have) / CGFloat(b - a)
                for i in a..<b { gaps[i] += extra }
            }
        }
        var x: CGFloat = 0
        centers = [0]
        for g in gaps { x += g; centers.append(x) }
    }

    // MARK: Activations

    func edgeX(_ p: Int, right: Bool) -> CGFloat {
        let n = active[p].count
        guard n > 0 else { return centers[p] }
        return centers[p] + CGFloat(n - 1) * barStep + (right ? barWidth / 2 : -barWidth / 2)
    }

    mutating func push(_ p: Int, _ y: CGFloat) { active[p].append(y) }

    mutating func pop(_ p: Int, _ y: CGFloat) {
        guard let start = active[p].popLast() else { return }
        let level = CGFloat(active[p].count)
        let r = CGRect(x: centers[p] - barWidth / 2 + level * barStep, y: start, width: barWidth, height: max(y - start, 12))
        bars.append(.shape(.roundedRect(3), rect: r, fill: theme.nodeFill, stroke: StrokeStyle(color: theme.nodeStroke, width: 1), shadow: false))
    }

    // MARK: Frames

    mutating func extend(_ lo: CGFloat, _ hi: CGFloat) {
        guard !blocks.isEmpty else { return }
        let i = blocks.count - 1
        let r = lo...hi
        blocks[i].content = blocks[i].content.map { min($0.lowerBound, lo)...max($0.upperBound, hi) } ?? r
    }

    var tintDepth: Int { blocks.filter(\.isRect).count }

    let tintAlpha: CGFloat = 0.07

    /// Opaque color matching what lies behind a label at x: background or box fill, plus open rect tints.
    func chip(at x: CGFloat, depth: Int) -> NSColor {
        let base = boxRanges.contains { $0.contains(x) } ? theme.clusterFill : style.edgeLabelBackground
        guard depth > 0 else { return base }
        return base.mixed(with: theme.accent, 1 - pow(1 - tintAlpha, CGFloat(depth)))
    }

    func chipColor(_ x: CGFloat) -> NSColor { chip(at: x, depth: tintDepth) }

    var tint: NSColor { theme.accent.withAlphaComponent(tintAlpha) }

    func tabLabel(_ kind: String) -> NSAttributedString {
        SceneText.string(kind, style.clusterTitleFont, theme.secondaryText)
    }
    func conditionLabel(_ text: String) -> NSAttributedString {
        let font = NSFont.systemFont(ofSize: style.edgeLabelFont.pointSize, weight: .medium)
        return SceneText.string("[\(text)]", font, theme.secondaryText, align: .left)
    }

    mutating func closeBlock(_ bottom: CGFloat) {
        guard let b = blocks.popLast() else { return }
        var lo = CGFloat.infinity, hi = -CGFloat.infinity
        if let c = b.content { lo = c.lowerBound - 18; hi = c.upperBound + 18 }
        if let c = b.children { lo = min(lo, c.lowerBound - 10); hi = max(hi, c.upperBound + 10) }
        if lo > hi { lo = (centers.first ?? 0) - 40; hi = (centers.last ?? 0) + 40 }
        if !b.isRect {
            let tabW = measure(tabLabel(b.kind), 400).width + 22
            var need = tabW + (b.label.isEmpty ? 0 : measure(conditionLabel(b.label), 400).width + 12) + 16
            for s in b.sections where !s.label.isEmpty { need = max(need, measure(conditionLabel(s.label), 400).width + 28) }
            if hi - lo < need { hi = lo + need }
        }
        let rect = CGRect(x: lo, y: b.top, width: hi - lo, height: bottom - b.top)
        if b.isRect {
            tints.append(.shape(.roundedRect(style.cornerRadius), rect: rect, fill: tint, stroke: nil, shadow: false))
        } else {
            drawFrame(b, rect)
        }
        if !blocks.isEmpty {
            let i = blocks.count - 1
            blocks[i].children = blocks[i].children.map { min($0.lowerBound, lo)...max($0.upperBound, hi) } ?? lo...hi
        }
    }

    mutating func drawFrame(_ b: Block, _ r: CGRect) {
        let radius = style.cornerRadius
        frames.append(.shape(.roundedRect(radius), rect: r, fill: nil, stroke: style.clusterStroke, shadow: false))
        let tab = tabLabel(b.kind)
        let ts = measure(tab, 400)
        let tabW = ts.width + 22
        let p = CGMutablePath()
        p.move(to: CGPoint(x: r.minX, y: r.minY + tabHeight))
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + radius))
        p.addArc(tangent1End: CGPoint(x: r.minX, y: r.minY), tangent2End: CGPoint(x: r.minX + radius, y: r.minY), radius: radius)
        p.addLine(to: CGPoint(x: r.minX + tabW, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX + tabW, y: r.minY + tabHeight - 7))
        p.addLine(to: CGPoint(x: r.minX + tabW - 7, y: r.minY + tabHeight))
        p.closeSubpath()
        frameLabels.append(.path(p, fill: theme.surfaceStrong, stroke: style.clusterStroke))
        frameLabels.append(.text(tab, rect: CGRect(x: r.minX + 9, y: r.minY + (tabHeight - ts.height) / 2, width: ts.width + 2, height: ts.height), background: nil))
        if !b.label.isEmpty {
            let c = conditionLabel(b.label)
            let cs = measure(c, 400)
            frameLabels.append(.text(c, rect: CGRect(x: r.minX + tabW + 10, y: r.minY + (tabHeight - cs.height) / 2, width: cs.width + 2, height: cs.height),
                                     background: chip(at: r.minX + tabW + 10, depth: b.depth)))
        }
        for s in b.sections {
            let d = CGMutablePath()
            d.move(to: CGPoint(x: r.minX, y: s.y))
            d.addLine(to: CGPoint(x: r.maxX, y: s.y))
            frames.append(.path(d, fill: nil, stroke: StrokeStyle(color: theme.clusterStroke, width: 1, dash: [4, 4])))
            if !s.label.isEmpty {
                let c = conditionLabel(s.label)
                let cs = measure(c, 400)
                frameLabels.append(.text(c, rect: CGRect(x: r.minX + 12, y: s.y + 6, width: cs.width + 2, height: cs.height),
                                         background: chip(at: r.minX + 12, depth: b.depth)))
            }
        }
    }

    // MARK: Run

    mutating func run() -> Scene {
        measureHeaders()
        computeColumns()
        for bi in model.boxes.indices {
            let members = model.participants.indices.filter { model.participants[$0].box == bi }
            if let lo = members.first, let hi = members.last {
                boxRanges.append((centers[lo] - headerSizes[lo].width / 2 - 14)...(centers[hi] + headerSizes[hi].width / 2 + 14))
            }
        }
        let n = model.participants.count
        let lifeTop = headerTop + headerHeight
        var y = lifeTop + 24
        var lastAnchor = y
        var number: Int?
        var step = 1

        for e in model.events {
            switch e {
            case let .autonumber(start, s, on):
                number = on ? start : nil
                step = s

            case let .message(from, to, text, dashed, head, both, activate, deactivate):
                guard let a = model.index(from), let b = model.index(to) else { continue }
                let label = text.isEmpty ? nil : messageText(text)
                let ls = label.map { measure($0, maxText) } ?? .zero
                let stroke = StrokeStyle(color: theme.edge, width: style.edgeWidth, dash: dashed ? [5, 4] : [])
                let marker: Marker = head == .arrow ? .arrow : head == .open ? .openArrow : head == .cross ? .cross : .none
                let num = number
                if let nn = number { number = nn + step }

                if a == b {
                    let top = y + max(0, (ls.height - selfLoopHeight) / 2) + 2
                    let x0 = edgeX(a, right: true)
                    if activate { push(a, top + selfLoopHeight) }
                    let x1 = edgeX(a, right: true)
                    let right = max(x0, x1) + selfLoopWidth
                    var start = CGPoint(x: x0, y: top)
                    if let num {
                        let c = numberBadge(num, at: CGPoint(x: x0 + 9, y: top))
                        start.x = c
                    }
                    messages.append(.line(points: [start, CGPoint(x: right, y: top), CGPoint(x: right, y: top + selfLoopHeight),
                                                   CGPoint(x: x1, y: top + selfLoopHeight)],
                                          curved: true, stroke: stroke, start: .none, end: marker))
                    if let label {
                        let lr = CGRect(x: right + 10, y: top + selfLoopHeight / 2 - ls.height / 2, width: ls.width + 1, height: ls.height)
                        messages.append(.text(SceneText.string(text, style.edgeLabelFont, theme.text, align: .left), rect: lr, background: chipColor(lr.midX)))
                        extend(centers[a], lr.maxX + 4)
                    } else {
                        extend(centers[a], right)
                    }
                    if deactivate { pop(a, top + selfLoopHeight) }
                    lastAnchor = top + selfLoopHeight
                    y = max(top + selfLoopHeight, y + ls.height) + messageGap
                } else {
                    let arrowY = y + (ls.height > 0 ? ls.height + labelGap : 4)
                    if activate { push(b, arrowY) }
                    let right = centers[b] > centers[a]
                    var sx = edgeX(a, right: right)
                    let ex = edgeX(b, right: !right)
                    if let num {
                        let c = numberBadge(num, at: CGPoint(x: centers[a], y: arrowY))
                        sx = right ? max(sx, c) : min(sx, centers[a] - (c - centers[a]))
                    }
                    var startMarker: Marker = .none
                    if both { startMarker = marker }
                    messages.append(.line(points: [CGPoint(x: sx, y: arrowY), CGPoint(x: ex, y: arrowY)],
                                          curved: false, stroke: stroke, start: startMarker, end: marker))
                    if let label {
                        let mid = (centers[a] + centers[b]) / 2
                        let lr = CGRect(x: mid - ls.width / 2, y: y, width: ls.width + 1, height: ls.height)
                        messages.append(.text(label, rect: lr, background: chipColor(mid)))
                    }
                    extend(min(centers[a], centers[b]), max(centers[a], centers[b]))
                    if deactivate { pop(a, arrowY) }
                    lastAnchor = arrowY
                    y = arrowY + messageGap
                }

            case let .note(place, ids, text):
                let idx = ids.compactMap(model.index)
                guard let first = idx.first else { continue }
                let t = noteText(text)
                let ts = measure(t, noteMax)
                let pad = CGSize(width: 11, height: 7)
                var w = ts.width + pad.width * 2
                let h = ts.height + pad.height * 2
                var x: CGFloat
                switch place {
                case .left: x = edgeX(first, right: false) - 10 - w
                case .right: x = edgeX(first, right: true) + 10
                case .over:
                    let lo = idx.map { centers[$0] }.min()!, hi = idx.map { centers[$0] }.max()!
                    if lo == hi {
                        w = max(w, 90)
                        x = lo - w / 2
                    } else {
                        let span = hi - lo + 56
                        if w < span { w = span }
                        x = (lo + hi) / 2 - w / 2
                    }
                }
                let r = CGRect(x: x, y: y, width: w, height: h)
                notes.append(.shape(.roundedRect(5), rect: r, fill: theme.noteFill, stroke: StrokeStyle(color: theme.noteStroke, width: 1), shadow: false))
                notes.append(.text(t, rect: CGRect(x: x + pad.width, y: y + pad.height, width: w - pad.width * 2, height: ts.height), background: nil))
                extend(r.minX, r.maxX)
                lastAnchor = r.maxY
                y = r.maxY + messageGap - 4

            case let .activate(id):
                if let p = model.index(id) { push(p, lastAnchor) }
            case let .deactivate(id):
                if let p = model.index(id) { pop(p, lastAnchor) }

            case let .frameStart(kind, label):
                y -= 4
                blocks.append(Block(isRect: false, kind: kind, label: label, top: y, depth: tintDepth))
                y += tabHeight + 14
            case let .frameSection(_, label):
                guard let i = blocks.lastIndex(where: { !$0.isRect }) else { continue }
                let dy = y - 6
                blocks[i].sections.append((dy, label))
                y = dy + (label.isEmpty ? 14 : 30)
            case .rectStart:
                blocks.append(Block(isRect: true, kind: "", label: "", top: y - 8, depth: tintDepth + 1))
                y += 6
            case .end:
                let bottom = y - 6
                closeBlock(bottom)
                y = bottom + messageGap - 2
            }
        }
        while !blocks.isEmpty { closeBlock(y - 6); y += 8 }

        let lifeBottom = y + 6
        for p in 0..<n { while !active[p].isEmpty { pop(p, lifeBottom - 6) } }

        // Lifelines and headers.
        for (i, p) in model.participants.enumerated() {
            let path = CGMutablePath()
            path.move(to: CGPoint(x: centers[i], y: lifeTop))
            path.addLine(to: CGPoint(x: centers[i], y: lifeBottom))
            lifelines.append(.path(path, fill: nil, stroke: StrokeStyle(color: theme.clusterStroke, width: 1, dash: [4, 4])))
            drawHeader(p, i, top: lifeTop - headerSizes[i].height)
        }
        // Boxes.
        var boxItems: [SceneItem] = []
        for (bi, box) in model.boxes.enumerated() {
            let members = model.participants.indices.filter { model.participants[$0].box == bi }
            guard let lo = members.first, let hi = members.last else { continue }
            let r = CGRect(x: centers[lo] - headerSizes[lo].width / 2 - 14, y: 0,
                           width: centers[hi] + headerSizes[hi].width / 2 + 14 - (centers[lo] - headerSizes[lo].width / 2 - 14),
                           height: lifeBottom + 12)
            boxItems.append(.shape(.roundedRect(style.clusterRadius), rect: r, fill: theme.clusterFill, stroke: style.clusterStroke, shadow: false))
            if !box.label.isEmpty {
                let t = SceneText.string(box.label, style.clusterTitleFont, theme.secondaryText)
                let s = measure(t, r.width - 16)
                boxItems.append(.text(t, rect: CGRect(x: r.minX + 8, y: 8, width: r.width - 16, height: s.height), background: nil))
            }
        }

        var scene = Scene(background: theme.background)
        scene.items = boxItems + tints + lifelines + frames + bars + frameLabels + messages + notes + headers
        style.finish(&scene, contentBounds: SceneBounds.of(scene.items), titleText: model.title.isEmpty ? nil : model.title)
        return scene
    }

    /// Draws a numbered badge centered at `at`; returns the x where the line should start (right side).
    mutating func numberBadge(_ n: Int, at c: CGPoint) -> CGFloat {
        let t = SceneText.string("\(n)", numberFont, theme.background)
        let s = measure(t, 100)
        let d: CGFloat = 17
        let w = max(d, s.width + 8)
        let r = CGRect(x: c.x - w / 2, y: c.y - d / 2, width: w, height: d)
        messages.append(.shape(.stadium, rect: r, fill: theme.edge, stroke: nil, shadow: false))
        messages.append(.text(t, rect: CGRect(x: r.minX, y: c.y - s.height / 2, width: w, height: s.height), background: nil))
        return r.maxX
    }

    mutating func drawHeader(_ p: SeqModel.Participant, _ i: Int, top: CGFloat) {
        let size = headerSizes[i]
        let cx = centers[i]
        let label = headerText(p)
        let ls = measure(label, style.maxLabelWidth)
        if p.actor {
            let f = actorFigure
            let y0 = top
            let headR: CGFloat = 7.5
            let fill = theme.nodeFill
            let stroke = StrokeStyle(color: theme.nodeStroke, width: style.strokeWidth)
            let body = CGMutablePath()
            let bw: CGFloat = 30, bt = y0 + headR * 2 + 4, bb = y0 + f
            body.move(to: CGPoint(x: cx - bw / 2, y: bb))
            body.addLine(to: CGPoint(x: cx - bw / 2, y: bt + 10))
            body.addArc(tangent1End: CGPoint(x: cx - bw / 2, y: bt), tangent2End: CGPoint(x: cx, y: bt), radius: 10)
            body.addArc(tangent1End: CGPoint(x: cx + bw / 2, y: bt), tangent2End: CGPoint(x: cx + bw / 2, y: bb), radius: 10)
            body.addLine(to: CGPoint(x: cx + bw / 2, y: bb))
            body.closeSubpath()
            headers.append(.path(body, fill: fill, stroke: stroke))
            headers.append(.shape(.circle, rect: CGRect(x: cx - headR, y: y0, width: headR * 2, height: headR * 2), fill: fill, stroke: stroke, shadow: false))
            headers.append(.text(label, rect: CGRect(x: cx - ls.width / 2 - 1, y: y0 + f + 6, width: ls.width + 2, height: ls.height), background: nil))
        } else {
            let r = CGRect(x: cx - size.width / 2, y: top, width: size.width, height: size.height)
            headers.append(.shape(.roundedRect(style.cornerRadius), rect: r, fill: theme.nodeFill, stroke: style.nodeStroke, shadow: true))
            headers.append(.text(label, rect: CGRect(x: cx - ls.width / 2 - 1, y: r.midY - ls.height / 2, width: ls.width + 2, height: ls.height), background: nil))
        }
    }
}
