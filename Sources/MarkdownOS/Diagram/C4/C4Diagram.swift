import AppKit

/// Native C4 renderer: parses the C4 macro syntax, lays it out with GraphLayout,
/// and draws it with the theme's C4 family colors.
@MainActor
enum C4Diagram {
    static func scene(_ source: String, theme: ResolvedTheme) throws -> Scene {
        let model = C4Parser.parse(source)
        guard !model.elements.isEmpty else {
            throw DiagramError.syntax(line: 1, message: "no C4 elements found (expected Person(...), System(...), Container(...))")
        }
        let style = DiagramStyle(theme)
        let fonts = Fonts(style)

        // Boundaries that contain at least one element.
        var used = Set<String>()
        for e in model.elements {
            var p = e.parent
            while let cur = p, let b = model.boundary(cur), used.insert(cur).inserted { p = b.parent }
        }

        var graph = LayoutGraph()
        graph.direction = model.leftRight ? .LR : .TB
        graph.nodeSpacing = style.nodeSpacing + 16
        graph.rankSpacing = style.rankSpacing + 30
        graph.clusterPadding = 20

        var boxes: [String: ElementBox] = [:]
        for e in model.elements {
            let box = ElementBox(e, theme: theme, fonts: fonts)
            boxes[e.alias] = box
            graph.nodes.append(.init(id: "e:" + e.alias, size: box.size,
                                     parent: e.parent.flatMap { used.contains($0) ? "b:" + $0 : nil }))
        }
        var boundaryTitles: [String: NSAttributedString] = [:]
        var boundaryIcons: [String: TechIcon] = [:]
        for b in model.boundaries where used.contains(b.alias) {
            let title = boundaryTitle(b, theme: theme, fonts: fonts)
            boundaryTitles[b.alias] = title
            let icon = b.sprite.flatMap(TechIcons.named)
                ?? (b.kind == .node ? TechIcons.resolve(b.type) ?? TechIcons.resolve(b.label) : nil)
            boundaryIcons[b.alias] = icon
            graph.clusters.append(.init(id: "b:" + b.alias,
                                        parent: b.parent.flatMap { used.contains($0) ? "b:" + $0 : nil },
                                        titleHeight: 30, minWidth: SceneText.measure(title).width + 40 + (icon == nil ? 0 : iconGap)))
        }

        func endpoint(_ alias: String) -> String? {
            if model.element(alias) != nil { return alias }
            for e in model.elements {
                var p = e.parent
                while let cur = p {
                    if cur == alias { return e.alias }
                    p = model.boundary(cur)?.parent
                }
            }
            return nil
        }

        struct RelDraw { var id: String; var reversed: Bool; var label: NSAttributedString?; var size: CGSize; var bi: Bool }
        var rels: [RelDraw] = []
        let dynamic = model.type == "C4Dynamic"
        var seq = 0
        for (i, r) in model.rels.enumerated() {
            guard let from = endpoint(r.from), let to = endpoint(r.to), from != to else { continue }
            var number: String?
            if dynamic { seq += 1; number = r.index ?? String(seq) } else { number = r.index }
            let label = relLabel(r, number: number, theme: theme, fonts: fonts)
            let size = label.map { SceneText.measure($0, maxWidth: 180) } ?? .zero
            let chip = size == .zero ? .zero : CGSize(width: size.width + 14, height: size.height + 8)
            let reversed = ["U", "Up", "L", "Left", "Back"].contains(r.dir)
            let id = "r\(i)"
            graph.edges.append(.init(id: id, from: "e:" + (reversed ? to : from), to: "e:" + (reversed ? from : to),
                                     labelSize: chip, minLength: 1))
            rels.append(RelDraw(id: id, reversed: reversed, label: label, size: size, bi: r.bi))
        }

        let layout = try GraphLayout.layout(graph)
        var scene = Scene(background: theme.background)

        var titles: [SceneItem] = []
        // Boundaries, outermost first.
        func depth(_ b: C4Model.Boundary) -> Int {
            var d = 0, p = b.parent
            while let cur = p { d += 1; p = model.boundary(cur)?.parent }
            return d
        }
        for b in model.boundaries.filter({ used.contains($0.alias) }).sorted(by: { depth($0) < depth($1) }) {
            guard let r = layout.clusters["b:" + b.alias] else { continue }
            let isNode = b.kind == .node
            let stroke = StrokeStyle(color: theme.clusterStroke, width: 1.2, dash: isNode ? [] : [6, 4])
            scene.add(.shape(.roundedRect(style.clusterRadius + 2), rect: r,
                             fill: isNode ? theme.clusterFill : nil, stroke: stroke, shadow: false))
            if let t = boundaryTitles[b.alias] {
                let chip = isNode ? theme.clusterFill : theme.background
                var x = r.minX + 14
                let s = SceneText.measure(t, maxWidth: r.width - 28 - (boundaryIcons[b.alias] == nil ? 0 : iconGap))
                if let icon = boundaryIcons[b.alias] {
                    let ir = CGRect(x: x, y: r.minY + 10 + s.height / 2 - 8, width: 16, height: 16)
                    titles.append(.shape(.roundedRect(4), rect: ir.insetBy(dx: -4, dy: -3), fill: chip, stroke: nil, shadow: false))
                    titles.append(contentsOf: icon.items(in: ir, color: theme.secondaryText, lineWidth: 1.3))
                    x += iconGap
                }
                titles.append(.text(t, rect: CGRect(x: x, y: r.minY + 10, width: s.width + 1, height: s.height), background: chip))
            }
        }

        // Relationships.
        var labelItems: [SceneItem] = []
        for rel in rels {
            guard var pts = layout.edges[rel.id], pts.count >= 2 else { continue }
            if rel.reversed { pts.reverse() }
            scene.add(.line(points: pts, curved: true, stroke: style.dashedEdge,
                            start: rel.bi ? .arrow : .none, end: .arrow))
            if let label = rel.label, let c = layout.edgeLabels[rel.id] {
                let r = CGRect(x: c.x - rel.size.width / 2, y: c.y - rel.size.height / 2,
                               width: rel.size.width + 1, height: rel.size.height)
                let inNode = model.boundaries.contains { b in
                    b.kind == .node && (layout.clusters["b:" + b.alias]?.contains(c) ?? false)
                }
                labelItems.append(.text(label, rect: r, background: inNode ? theme.clusterFill : style.edgeLabelBackground))
            }
        }

        // Elements.
        for e in model.elements {
            guard let box = boxes[e.alias], let r = layout.nodes["e:" + e.alias] else { continue }
            box.draw(in: r, scene: &scene, style: style)
        }
        scene.items.append(contentsOf: titles)
        scene.items.append(contentsOf: labelItems)

        style.finish(&scene, contentBounds: SceneBounds.of(scene.items), titleText: model.title.isEmpty ? nil : model.title)
        return scene
    }

    static let iconGap: CGFloat = 22
    static let iconSize: CGFloat = 22

    // MARK: Text

    struct Fonts {
        let label: NSFont
        let type: NSFont
        let descr: NSFont
        let relLabel: NSFont
        let relTechn: NSFont
        let boundary: NSFont
        let boundaryType: NSFont

        @MainActor init(_ style: DiagramStyle) {
            label = NSFont.systemFont(ofSize: style.nodeFont.pointSize + 1, weight: .semibold)
            type = style.nodeSecondaryFont.withSize(style.nodeSecondaryFont.pointSize - 0.5)
            descr = style.nodeSecondaryFont
            relLabel = NSFont.systemFont(ofSize: style.edgeLabelFont.pointSize, weight: .medium)
            relTechn = NSFontManager.shared.convert(style.edgeLabelFont.withSize(style.edgeLabelFont.pointSize - 1),
                                                    toHaveTrait: .italicFontMask)
            boundary = style.clusterTitleFont
            boundaryType = style.edgeLabelFont
        }
    }

    private static func boundaryTitle(_ b: C4Model.Boundary, theme: ResolvedTheme, fonts: Fonts) -> NSAttributedString {
        let s = NSMutableAttributedString(string: b.label, attributes: [
            .font: fonts.boundary, .foregroundColor: theme.text, .paragraphStyle: SceneText.paragraph(.left),
        ])
        if !b.type.isEmpty {
            s.append(NSAttributedString(string: "  [\(b.type)]", attributes: [
                .font: fonts.boundaryType, .foregroundColor: theme.secondaryText, .paragraphStyle: SceneText.paragraph(.left),
            ]))
        }
        return s
    }

    private static func relLabel(_ r: C4Model.Rel, number: String?, theme: ResolvedTheme, fonts: Fonts) -> NSAttributedString? {
        let text = (number.map { "\($0). " } ?? "") + r.label
        guard !text.isEmpty || !r.techn.isEmpty else { return nil }
        let p = SceneText.paragraph(.center)
        let s = NSMutableAttributedString(string: text, attributes: [.font: fonts.relLabel, .foregroundColor: theme.text, .paragraphStyle: p])
        if !r.techn.isEmpty {
            if s.length > 0 { s.append(NSAttributedString(string: "\n", attributes: [.font: fonts.relLabel, .paragraphStyle: p])) }
            s.append(NSAttributedString(string: "[\(r.techn)]", attributes: [
                .font: fonts.relTechn, .foregroundColor: theme.secondaryText, .paragraphStyle: p,
            ]))
        }
        return s
    }

    /// One measured element: its shape, colors and text block.
    struct ElementBox {
        let element: C4Model.Element
        let text: NSAttributedString
        let textSize: CGSize
        let size: CGSize
        let top: CGFloat      // space above the text area (person head, cylinder lid)
        let bottom: CGFloat
        let fill: NSColor
        let ink: NSColor
        let icon: TechIcon?

        @MainActor init(_ e: C4Model.Element, theme: ResolvedTheme, fonts: Fonts) {
            element = e
            switch (e.kind, e.ext) {
            case (_, true): fill = theme.c4External
            case (.person, _): fill = theme.c4Person
            case (.system, _): fill = theme.c4System
            case (.container, _): fill = theme.c4Container
            case (.component, _): fill = theme.c4Component
            }
            ink = (e.kind == .component && !e.ext) ? theme.c4ComponentText : theme.c4Text

            let typeName: String
            switch e.kind {
            case .person: typeName = "Person"
            case .system: typeName = "Software System"
            case .container: typeName = "Container"
            case .component: typeName = "Component"
            }
            var typeText = "[\(typeName)\(e.techn.isEmpty ? "" : ": " + e.techn)]"
            if e.ext && (e.kind == .person || e.kind == .system) { typeText = "[External \(typeName)]" }

            let p = NSMutableParagraphStyle()
            p.alignment = .center
            p.lineBreakMode = .byWordWrapping
            p.lineSpacing = 1
            let p2 = p.mutableCopy() as! NSMutableParagraphStyle
            p2.paragraphSpacingBefore = 3
            let p3 = p.mutableCopy() as! NSMutableParagraphStyle
            p3.paragraphSpacingBefore = 8
            let s = NSMutableAttributedString(string: e.label, attributes: [.font: fonts.label, .foregroundColor: ink, .paragraphStyle: p])
            s.append(NSAttributedString(string: "\n" + typeText, attributes: [
                .font: fonts.type, .foregroundColor: ink.withAlphaComponent(0.78), .paragraphStyle: p2,
            ]))
            if !e.descr.isEmpty {
                s.append(NSAttributedString(string: "\n" + e.descr, attributes: [
                    .font: fonts.descr, .foregroundColor: ink.withAlphaComponent(0.92), .paragraphStyle: p3,
                ]))
            }
            text = s
            textSize = SceneText.measure(s, maxWidth: 196)
            var found = e.sprite.flatMap(TechIcons.named)
            if found == nil, e.kind != .person {
                found = TechIcons.resolve(e.techn) ?? TechIcons.resolve(e.label)
            }
            icon = found
            let iconH: CGFloat = found == nil ? 0 : C4Diagram.iconSize + 6

            var w = max(170, min(240, textSize.width + 40))
            var t: CGFloat = 0, b: CGFloat = 0
            switch e.shape {
            case .person: t = 30
            case .db: t = 14; b = 6
            case .queue: w += 20
            case .box: break
            }
            top = t
            bottom = b
            size = CGSize(width: w, height: max(textSize.height + iconH + 34, 92) + t + b)
        }

        @MainActor func draw(in r: CGRect, scene: inout Scene, style: DiagramStyle) {
            let stroke = StrokeStyle(color: fill.mixed(with: .black, 0.18), width: 1)
            let kind: ShapeKind
            switch element.shape {
            case .person: kind = .person
            case .db: kind = .cylinder
            case .queue: kind = .queue
            case .box: kind = .roundedRect(style.clusterRadius)
            }
            scene.add(.shape(kind, rect: r, fill: fill, stroke: stroke, shadow: true))
            let shift: CGFloat = element.shape == .queue ? -8 : 0
            let body = CGRect(x: r.minX, y: r.minY + top, width: r.width, height: r.height - top - bottom)
            let tw = min(196, r.width - 24)
            let iconH: CGFloat = icon == nil ? 0 : C4Diagram.iconSize + 6
            let top = body.midY - (textSize.height + iconH) / 2
            if let icon {
                let s = C4Diagram.iconSize
                scene.items.append(contentsOf: icon.items(in: CGRect(x: body.midX + shift - s / 2, y: top, width: s, height: s),
                                                          color: ink.withAlphaComponent(0.8), lineWidth: 1.5))
            }
            let rect = CGRect(x: body.midX - tw / 2 + shift, y: top + iconH, width: tw, height: textSize.height)
            scene.add(.text(text, rect: rect, background: nil))
        }
    }
}

/// Bounding box of drawn scene items (text chips included).
enum SceneBounds {
    static func of(_ items: [SceneItem]) -> CGRect {
        var box = CGRect.null
        for item in items {
            switch item {
            case let .shape(_, rect, _, stroke, _):
                box = box.union(rect.insetBy(dx: -(stroke?.width ?? 0), dy: -(stroke?.width ?? 0)))
            case let .line(points, _, _, _, _):
                for p in points { box = box.union(CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10)) }
            case let .text(_, rect, bg):
                box = box.union(bg == nil ? rect : rect.insetBy(dx: -4, dy: -2))
            case let .path(path, _, stroke):
                box = box.union(path.boundingBoxOfPath.insetBy(dx: -(stroke?.width ?? 0), dy: -(stroke?.width ?? 0)))
            }
        }
        return box.isNull ? .zero : box.integral
    }
}
