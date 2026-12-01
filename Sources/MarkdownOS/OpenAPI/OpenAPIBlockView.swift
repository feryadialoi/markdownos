import AppKit

/// Renders an OpenAPI 3 / Swagger 2 spec (a fenced ```openapi block, or a whole spec file)
/// as native grouped lists: operations by tag, schemas, and lazily built details.
@MainActor
final class OpenAPIBlockView: NSView, BlockView {
    var onHeightChange: (() -> Void)?
    let sourceText: String

    private let source: String
    private let info: String
    private var context: BlockContext
    private var spec: OASpec?
    private var errorTitle = ""
    private var errorMessage: String?
    private var state: [String: Bool] = [:]
    private var expandEverything = false
    private var content: OABox?
    private var opRows: [OADisclosure] = []
    private var modelRows: [OADisclosure] = []
    private var lastWidth: CGFloat = 0

    override var isFlipped: Bool { true }

    init(source: String, info: String, context: BlockContext) {
        self.source = source
        self.info = info.trimmingCharacters(in: .whitespaces)
        self.context = context
        let head = self.info.isEmpty ? "```openapi" : "```openapi \(self.info)"
        sourceText = "\(head)\n\(source)\(source.hasSuffix("\n") || source.isEmpty ? "" : "\n")```"
        super.init(frame: .zero)
        load()
        rebuild()
    }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: BlockView

    func height(forWidth width: CGFloat) -> CGFloat {
        lastWidth = width
        guard let content else { return 0 }
        let h = content.place(width)
        content.frame = CGRect(x: 0, y: 0, width: width, height: h)
        return h
    }

    func apply(_ context: BlockContext) {
        let reload = context.baseURL != self.context.baseURL
        self.context = context
        if reload { load() }
        rebuild()
        if lastWidth > 0 { _ = height(forWidth: lastWidth) }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if newSize.width != lastWidth, newSize.width > 0 { _ = height(forWidth: newSize.width) }
    }

    /// Opens every operation, response and nested schema. Used by the headless preview.
    func expandAllForPreview() {
        expandEverything = true
        rebuild()
    }

    // MARK: Loading

    private func load() {
        spec = nil
        errorMessage = nil
        var text = source
        if let file = Self.fileArgument(info) {
            let url = URL(fileURLWithPath: (file as NSString).expandingTildeInPath,
                          relativeTo: file.hasPrefix("/") || file.hasPrefix("~") ? nil : context.baseURL)
            guard let s = try? String(contentsOf: url, encoding: .utf8) else {
                errorTitle = "Spec file not found"
                errorMessage = "Could not read \(file)" + (context.baseURL == nil ? "" : " relative to \(context.baseURL!.path)") + "."
                return
            }
            text = s
        }
        do {
            let root = try SpecParser.parse(text)
            guard OASpec.detect(root) else {
                errorTitle = "Not an OpenAPI document"
                errorMessage = "Expected a top-level `openapi` or `swagger` field and `paths`."
                return
            }
            spec = OASpec(root)
        } catch {
            errorTitle = "Could not parse the spec"
            errorMessage = error.localizedDescription
        }
    }

    static func fileArgument(_ info: String) -> String? {
        guard let r = info.range(of: #"file\s*=\s*("[^"]*"|'[^']*'|\S+)"#, options: .regularExpression) else { return nil }
        var v = String(info[r].split(separator: "=", maxSplits: 1).last ?? "").trimmingCharacters(in: .whitespaces)
        if v.count >= 2, let f = v.first, f == "\"" || f == "'", v.last == f { v = String(v.dropFirst().dropLast()) }
        return v.isEmpty ? nil : v
    }

    // MARK: Building

    private func rebuild() {
        content?.removeFromSuperview()
        opRows = []
        modelRows = []
        appearance = NSAppearance(named: context.theme.dark ? .darkAqua : .aqua)
        let root: OABox
        if let spec {
            root = OABuilder(view: self, spec: spec, t: context.theme).build()
        } else {
            root = OABuilder.errorBanner(title: errorTitle, message: errorMessage ?? "", t: context.theme)
        }
        content = root
        addSubview(root)
    }

    fileprivate func isOpen(_ key: String, default def: Bool) -> Bool {
        if expandEverything { state[key] = true; return true }
        return state[key] ?? def
    }

    fileprivate func register(_ d: OADisclosure, op: Bool = false, model: Bool = false) {
        d.onToggle = { [weak self] row in self?.toggled(row) }
        if op { opRows.append(d) }
        if model { modelRows.append(d) }
    }

    private func toggled(_ row: OADisclosure) {
        state[row.key] = row.isOpen
        changed()
    }

    fileprivate func expandAll(_ open: Bool) {
        for r in opRows where r.isOpen != open {
            r.setOpen(open)
            state[r.key] = open
        }
        if !open {
            for r in modelRows where r.isOpen {
                r.setOpen(false)
                state[r.key] = false
            }
        }
        changed()
    }

    private func changed() {
        if let cb = onHeightChange {
            cb()
        } else if lastWidth > 0 {
            let h = height(forWidth: lastWidth)
            setFrameSize(NSSize(width: lastWidth, height: h))
        }
    }
}

// MARK: - Builder

@MainActor
private struct OABuilder {
    unowned let view: OpenAPIBlockView
    let spec: OASpec
    let t: ResolvedTheme

    init(view: OpenAPIBlockView, spec: OASpec, t: ResolvedTheme) {
        self.view = view
        self.spec = spec
        self.t = t
    }

    private var groupFill: NSColor { t.surface }
    private var insetFill: NSColor { t.background }

    func build() -> OABox {
        let root = OAStack()
        root.add(header(), gap: 0)
        root.add(OARule(t.border), gap: 18)
        for tag in spec.tags {
            root.add(tagSection(tag), gap: 22)
        }
        let names = spec.schemaNames
        if !names.isEmpty {
            root.add(schemasSection(names), gap: 26)
        }
        if spec.tags.isEmpty, names.isEmpty {
            root.add(OAText(oaAttr("This spec has no operations or schemas.", t.font(13), t.secondaryText)), gap: 16)
        }
        return root
    }

    // MARK: Header

    private func header() -> OABox {
        let s = OAStack()
        let title = OAFlow()
        title.spacing = 8
        title.add(OAText(oaAttr(spec.title, t.font(22, .bold), t.text)))
        if let v = spec.version {
            title.add(badge("v" + v, t.accent))
        }
        title.add(badge(spec.specLabel, nil))
        s.add(title, gap: 0)
        if let summary = spec.info["summary"]?.str {
            s.add(OATextView(oaInline(summary, size: 14, color: t.text, t: t)), gap: 6)
        }
        if let desc = spec.info["description"]?.str, !desc.isEmpty {
            s.add(OATextView(oaInline(desc, size: 13.5, color: t.secondaryText, t: t)), gap: 8)
        }
        let servers = spec.servers
        if !servers.isEmpty {
            s.add(sectionLabel(servers.count == 1 ? "Server" : "Servers"), gap: 16)
            let g = OAGroup(fill: groupFill, stroke: t.border, separator: t.oaHairline)
            g.radius = 8
            g.separatorInset = 36
            for sv in servers {
                let line = OALine()
                line.spacing = 10
                line.add(OAIcon(oaSymbol("server.rack", size: 11 * t.scale, color: t.tertiaryText), side: 14 * t.scale))
                line.add(OAText(oaAttr(sv.url, t.mono(12.5), t.text), lines: 1), minWidth: 40)
                if !sv.description.isEmpty {
                    line.addRight(OAText(oaAttr(sv.description, t.font(12), t.secondaryText), lines: 1))
                }
                g.add(OAPad(line, NSEdgeInsets(top: 7, left: 12, bottom: 7, right: 12)))
            }
            s.add(g, gap: 6)
        }
        var meta: [String] = []
        if let c = spec.info["contact"], let n = (c["name"] ?? c["email"] ?? c["url"])?.display { meta.append("Contact: \(n)") }
        if let l = spec.info["license"]?["name"]?.display { meta.append("License: \(l)") }

        let stats = OALine()
        stats.minHeight = 24
        let opCount = spec.operations.count
        let parts = ["\(opCount) operation\(opCount == 1 ? "" : "s")",
                     "\(spec.tags.count) tag\(spec.tags.count == 1 ? "" : "s")",
                     "\(spec.schemaNames.count) schema\(spec.schemaNames.count == 1 ? "" : "s")"] + meta
        stats.add(OAText(oaAttr(parts.joined(separator: "  \u{00B7}  "), t.font(12), t.secondaryText), lines: 1), minWidth: 60)
        if opCount > 0 {
            stats.addRight(OAButton("Expand All", symbol: "rectangle.expand.vertical", t: t) { [weak view] _ in view?.expandAll(true) })
            stats.addRight(OAButton("Collapse All", symbol: "rectangle.compress.vertical", t: t) { [weak view] _ in view?.expandAll(false) })
        }
        s.add(stats, gap: 14)
        return s
    }

    private func badge(_ text: String, _ color: NSColor?) -> OAChip {
        let c = OAChip(oaAttr(text, t.font(11.5, .medium), color ?? t.secondaryText),
                       fill: color.map(t.oaTint) ?? t.surfaceStrong)
        c.padH = 7
        c.padV = 2.5
        c.radius = 6
        return c
    }

    private func sectionLabel(_ text: String) -> OAText {
        OAText(oaAttr(text.uppercased(), t.font(11, .semibold), t.secondaryText, kern: 0.6), lines: 1)
    }

    private func sectionTitle(_ title: String, count: Int, description: String) -> OABox {
        let s = OAStack()
        let line = OALine()
        line.spacing = 8
        line.add(OAText(oaAttr(title, t.font(16, .semibold), t.text), lines: 1), minWidth: 30)
        line.add(OAText(oaAttr("\(count)", t.font(12, .medium), t.tertiaryText), lines: 1))
        s.add(line, gap: 0)
        if !description.isEmpty {
            s.add(OATextView(oaInline(description, size: 12.5, color: t.secondaryText, t: t)), gap: 3)
        }
        return s
    }

    // MARK: Operations

    private func tagSection(_ tag: OATag) -> OABox {
        let s = OAStack()
        s.add(OAPad(sectionTitle(tag.name, count: tag.ops.count, description: tag.description),
                    NSEdgeInsets(top: 0, left: 2, bottom: 0, right: 0)), gap: 0)
        let g = OAGroup(fill: groupFill, stroke: t.border, separator: t.oaHairline)
        g.separatorInset = 0
        for i in tag.ops {
            g.add(opRow(spec.operations[i], tag: tag.name))
        }
        s.add(g, gap: 10)
        return s
    }

    private func pathText(_ path: String, deprecated: Bool) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let font = t.mono(13, .medium)
        let base = deprecated ? t.tertiaryText : t.text
        var rest = Substring(path)
        while let open = rest.firstIndex(of: "{"), let close = rest[open...].firstIndex(of: "}") {
            out.append(oaAttr(String(rest[..<open]), font, base, strike: deprecated))
            out.append(oaAttr(String(rest[open...close]), font, deprecated ? t.tertiaryText : t.accent, strike: deprecated))
            rest = rest[rest.index(after: close)...]
        }
        out.append(oaAttr(String(rest), font, base, strike: deprecated))
        return out
    }

    private func methodPill(_ method: String) -> OAChip {
        let c = t.oaMethodColor(method)
        let chip = OAChip(oaAttr(method.uppercased(), t.mono(10.5, .bold), c, kern: 0.3), fill: t.oaTint(c))
        chip.minWidth = 60 * t.scale
        chip.padV = 3
        return chip
    }

    private func opRow(_ op: OAOperation, tag: String) -> OADisclosure {
        let line = OALine()
        line.spacing = 10
        line.minHeight = 22
        line.add(methodPill(op.method))
        line.add(OAText(pathText(op.path, deprecated: op.deprecated), lines: 1), minWidth: 60)
        if !op.summary.isEmpty {
            line.add(OAText(oaAttr(op.summary, t.font(13), op.deprecated ? t.tertiaryText : t.secondaryText), lines: 1), minWidth: 80)
        }
        if op.deprecated {
            line.addRight(OAChip(oaAttr("Deprecated", t.font(10.5, .medium), t.warning), fill: t.oaTint(t.warning)))
        }
        let spec = spec
        let curlButton = OAButton("curl", symbol: "terminal", t: t) { b in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(spec.curl(op), forType: .string)
            b.flash("Copied")
        }
        curlButton.toolTip = "Copy as curl"
        line.addRight(curlButton)
        let key = "\(op.key)#\(tag)"
        let builder = self
        let d = OADisclosure(key: key, header: line, t: t, open: view.isOpen(key, default: false)) {
            builder.opBody(op, key: key)
        }
        d.padV = 7
        d.openSeparator = t.oaHairline
        view.register(d, op: true)
        return d
    }

    private func opBody(_ op: OAOperation, key: String) -> OABox {
        let s = OAStack(insets: NSEdgeInsets(top: 14, left: 44, bottom: 18, right: 16))
        var gap: CGFloat = 0
        func add(_ v: OABox, _ g: CGFloat) {
            s.add(v, gap: s.isEmpty ? 0 : g)
        }
        if op.deprecated {
            add(banner("This operation is deprecated.", color: t.warning, symbol: "exclamationmark.triangle.fill"), 0)
        }
        if !op.description.isEmpty {
            add(OATextView(oaInline(op.description, size: 13, color: t.text, t: t)), 10)
        }
        gap = 20
        if !op.params.isEmpty {
            add(sectionLabel("Parameters"), gap)
            let g = OAGroup(fill: insetFill, stroke: t.border, separator: t.oaHairline)
            g.radius = 8
            for p in op.params { g.add(paramRow(p)) }
            add(g, 8)
        }
        if let body = op.body {
            let line = OALine()
            line.add(sectionLabel("Request Body"))
            if body.required { line.add(requiredMark()) }
            add(line, gap)
            if !body.description.isEmpty {
                add(OATextView(oaInline(body.description, size: 12.5, color: t.secondaryText, t: t)), 6)
            }
            for m in body.content {
                add(mediaView(m, key: key + "/body/" + m.type, fill: insetFill, altFill: groupFill), 8)
            }
        }
        if !op.responses.isEmpty {
            add(sectionLabel("Responses"), gap)
            let g = OAGroup(fill: insetFill, stroke: t.border, separator: t.oaHairline)
            g.radius = 8
            for r in op.responses { g.add(responseRow(r, key: key + "/resp/" + r.code)) }
            add(g, 8)
        }
        if !op.security.isEmpty {
            add(sectionLabel("Security"), gap)
            let f = OAFlow()
            for sname in op.security {
                let chip = OAChip(oaAttr(sname, t.mono(11.5), t.text), fill: t.surfaceStrong,
                                  icon: oaSymbol("lock.fill", size: 9 * t.scale, color: t.secondaryText))
                chip.padH = 7
                chip.padV = 3
                f.add(chip)
            }
            add(f, 8)
        }
        if s.isEmpty {
            add(OAText(oaAttr("No parameters, body or responses.", t.font(12.5), t.secondaryText)), 0)
        }
        return s
    }

    private func requiredMark() -> OAText {
        OAText(oaAttr("required", t.font(10.5, .medium), t.caution), lines: 1)
    }

    private func banner(_ text: String, color: NSColor, symbol: String) -> OABox {
        let g = OAGroup(fill: color.withAlphaComponent(t.dark ? 0.14 : 0.08), stroke: color.withAlphaComponent(0.35), separator: .clear)
        g.radius = 8
        let line = OALine()
        line.add(OAIcon(oaSymbol(symbol, size: 11 * t.scale, color: color), side: 14 * t.scale))
        line.add(OAText(oaAttr(text, t.font(12.5, .medium), t.text), lines: 1), minWidth: 40)
        g.add(OAPad(line, NSEdgeInsets(top: 7, left: 10, bottom: 7, right: 10)))
        return g
    }

    private func constraintFlow(_ cons: [OAConstraint]) -> OAFlow? {
        guard !cons.isEmpty else { return nil }
        let f = OAFlow()
        f.spacing = 5
        f.lineSpacing = 5
        for c in cons {
            let a = NSMutableAttributedString()
            let fill: NSColor
            switch c.kind {
            case .flag:
                a.append(oaAttr(c.label, t.font(11, .medium), t.secondaryText))
                fill = t.surfaceStrong
            case .warn:
                a.append(oaAttr(c.label, t.font(11, .medium), t.warning))
                fill = t.oaTint(t.warning)
            case .enumeration, .value:
                a.append(oaAttr(c.label + "  ", t.font(11), t.secondaryText))
                for (i, v) in c.values.enumerated() {
                    if i > 0 { a.append(oaAttr(" \u{00B7} ", t.mono(11), t.tertiaryText)) }
                    a.append(oaAttr(v, t.mono(11), t.text))
                }
                fill = t.surfaceStrong
            }
            let chip = OAChip(a, fill: fill)
            chip.padV = 2.5
            f.add(chip)
        }
        return f
    }

    private func paramRow(_ p: JObject) -> OABox {
        let schemaRaw = p["schema"] ?? .object(p)
        let schema = spec.d(schemaRaw) ?? .null
        let left = OAStack()
        let nameLine = OALine()
        nameLine.spacing = 6
        nameLine.add(OAText(oaAttr(p["name"]?.display ?? "", t.mono(12.5, .semibold), t.text, strike: p["deprecated"]?.bool == true), lines: 1), minWidth: 30)
        left.add(nameLine, gap: 0)
        let tags = OALine()
        tags.spacing = 6
        let loc = p["in"]?.display ?? ""
        let inChip = OAChip(oaAttr(loc, t.font(10.5, .medium), t.secondaryText), fill: t.surfaceStrong)
        inChip.padH = 5
        tags.add(inChip)
        if p["required"]?.bool == true { tags.add(requiredMark()) }
        left.add(tags, gap: 4)

        let right = OAStack()
        right.add(OAText(oaAttr(spec.typeLabel(schemaRaw), t.mono(12), t.secondaryText)), gap: 0)
        if let desc = p["description"]?.str ?? schema["description"]?.str, !desc.isEmpty {
            right.add(OATextView(oaInline(desc, size: 12.5, color: t.text, t: t)), gap: 4)
        }
        if let f = constraintFlow(spec.constraints(schema, example: p["example"], deprecated: p["deprecated"]?.bool ?? false)) {
            right.add(f, gap: 6)
        }
        return OAPad(OAColumns(left, right), NSEdgeInsets(top: 9, left: 12, bottom: 10, right: 12))
    }

    private func mediaView(_ m: OAMedia, key: String, fill: NSColor, altFill: NSColor) -> OABox {
        let s = OAStack()
        let ct = OAChip(oaAttr(m.type, t.mono(11), t.secondaryText), fill: nil, stroke: t.border)
        let line = OALine()
        line.add(ct)
        if let schema = m.media["schema"] {
            line.add(OAText(oaAttr(spec.typeLabel(schema), t.mono(11.5), typeColor(schema)), lines: 1), minWidth: 30)
        }
        s.add(line, gap: 0)
        if let schema = m.media["schema"] {
            s.add(schemaTree(schema, key: key, fill: fill), gap: 8)
        }
        if let ex = spec.mediaExample(m.media), !ex.isNull {
            let isJSON: Bool
            if case .string = ex { isJSON = false } else { isJSON = true }
            s.add(OACode(title: "Example", code: spec.exampleText(ex), language: isJSON ? "json" : nil, t: t, fill: fill), gap: 8)
        }
        return s
    }

    private func responseRow(_ r: OAResponse, key: String) -> OABox {
        let line = OALine()
        line.spacing = 10
        line.minHeight = 20
        let c = t.oaStatusColor(r.code)
        let chip = OAChip(oaAttr(r.code, t.mono(11.5, .semibold), c), fill: t.oaTint(c))
        chip.minWidth = 46 * t.scale
        line.add(chip)
        line.add(OAText(oaAttr(r.description.isEmpty ? "No description" : r.description.replacingOccurrences(of: "\n", with: " "),
                               t.font(13), r.description.isEmpty ? t.tertiaryText : t.text), lines: 1), minWidth: 40)
        if r.content.isEmpty {
            line.addRight(OAText(oaAttr("No body", t.font(11.5), t.tertiaryText), lines: 1))
            return OAPad(line, NSEdgeInsets(top: 7, left: 32, bottom: 7, right: 12))
        }
        line.addRight(OAText(oaAttr(r.content.map(\.type).joined(separator: ", "), t.mono(11), t.tertiaryText), lines: 1))
        let builder = self
        let d = OADisclosure(key: key, header: line, t: t, open: view.isOpen(key, default: r.code.hasPrefix("2"))) {
            let s = OAStack(insets: NSEdgeInsets(top: 2, left: 32, bottom: 14, right: 14))
            for (i, m) in r.content.enumerated() {
                s.add(builder.mediaView(m, key: key + "/" + m.type, fill: builder.groupFill, altFill: builder.insetFill), gap: i == 0 ? 0 : 14)
            }
            return s
        }
        d.padH = 12
        d.padV = 7
        d.chevronSpace = 20
        view.register(d)
        return d
    }

    // MARK: Schema tree

    private func schemaTree(_ raw: JV, key: String, fill: NSColor) -> OABox {
        let g = OAGroup(fill: fill, stroke: t.border, separator: t.oaHairline)
        g.radius = 8
        let items = spec.children(raw, stack: [])
        if items.isEmpty {
            let s = OAStack()
            s.add(OAText(oaAttr(spec.typeLabel(raw), t.mono(12, .medium), typeColor(raw))), gap: 0)
            let sch = spec.d(raw) ?? .null
            if let desc = sch["description"]?.str, !desc.isEmpty {
                s.add(OATextView(oaInline(desc, size: 12, color: t.secondaryText, t: t)), gap: 3)
            }
            if let f = constraintFlow(spec.constraints(sch)) { s.add(f, gap: 6) }
            g.add(OAPad(s, NSEdgeInsets(top: 8, left: 12, bottom: 9, right: 12)))
            return g
        }
        for row in treeRows(items, key: key, depth: 0) { g.add(row) }
        return g
    }

    private func typeColor(_ raw: JV) -> NSColor {
        spec.innerRef(raw) != nil ? t.accent : t.secondaryText
    }

    private func treeRows(_ items: [OATreeItem], key: String, depth: Int) -> [OABox] {
        var rows: [OABox] = []
        for item in items {
            switch item {
            case .variantHeader(let label):
                rows.append(OAPad(OAText(oaAttr(label.uppercased(), t.font(10, .semibold), t.tertiaryText, kern: 0.5), lines: 1),
                                  NSEdgeInsets(top: 7, left: 30, bottom: 5, right: 12)))
            case let .field(name, schema, required, variant, stack):
                rows.append(fieldRow(name: name, schema: schema, required: required, variant: variant, stack: stack,
                                     key: key + "/" + name, depth: depth))
            }
        }
        return rows
    }

    private func fieldRow(name: String, schema: JV, required: Bool, variant: Bool, stack: [String], key: String, depth: Int) -> OABox {
        let sch = spec.d(schema) ?? .null
        let inner = spec.innerRef(schema)
        let circular = inner.map(stack.contains) ?? false
        let head = OAStack()
        let line = OALine()
        line.spacing = 8
        line.add(OAText(oaAttr(name, t.mono(12.5, variant ? .regular : .medium), variant ? t.accent : t.text,
                               strike: sch["deprecated"]?.bool == true), lines: 1), minWidth: 30)
        let typeText = spec.typeLabel(schema)
        if !(variant && typeText == name) {
            line.add(OAText(oaAttr(typeText, t.mono(11.5), typeColor(schema)), lines: 1), minWidth: 30)
        }
        if required { line.add(requiredMark()) }
        if circular {
            let c = OAChip(oaAttr("circular", t.font(10.5, .medium), t.important), fill: t.oaTint(t.important),
                           icon: oaSymbol("arrow.triangle.2.circlepath", size: 8.5 * t.scale, weight: .semibold, color: t.important))
            line.add(c)
        }
        head.add(line, gap: 0)
        if let desc = (sch["description"] ?? sch["title"])?.str, !desc.isEmpty {
            head.add(OAText(oaInline(desc, size: 12, color: t.secondaryText, t: t)), gap: 3)
        }
        if let f = constraintFlow(spec.constraints(sch)) { head.add(f, gap: 6) }

        guard !circular, spec.hasChildren(schema), depth < 24 else {
            return OAPad(head, NSEdgeInsets(top: 7, left: 30, bottom: 8, right: 12))
        }
        let builder = self
        let d = OADisclosure(key: key, header: head, t: t, open: view.isOpen(key, default: false)) {
            let s = OAStack(insets: NSEdgeInsets(top: 0, left: 18, bottom: 4, right: 0))
            s.guideColor = builder.t.border
            s.guideX = 17.5
            let g = OAGroup(fill: nil, stroke: nil, separator: builder.t.oaHairline)
            g.separatorInset = 30
            for r in builder.treeRows(builder.spec.children(schema, stack: stack), key: key, depth: depth + 1) { g.add(r) }
            s.add(g, gap: 0)
            return s
        }
        d.padH = 10
        d.padV = 7
        d.chevronSpace = 20
        d.hoverInset = 3
        view.register(d)
        return d
    }

    // MARK: Schemas

    private func schemasSection(_ names: [String]) -> OABox {
        let s = OAStack()
        s.add(OAPad(sectionTitle("Schemas", count: names.count, description: ""), NSEdgeInsets(top: 0, left: 2, bottom: 0, right: 0)), gap: 0)
        let g = OAGroup(fill: groupFill, stroke: t.border, separator: t.oaHairline)
        for n in names { g.add(modelRow(n)) }
        s.add(g, gap: 10)
        return s
    }

    private func modelRow(_ name: String) -> OADisclosure {
        let raw = spec.schemaRef(name)
        let sch = spec.d(raw) ?? .null
        let line = OALine()
        line.spacing = 10
        line.minHeight = 22
        line.add(OAIcon(oaSymbol("curlybraces", size: 11 * t.scale, weight: .medium, color: t.tertiaryText), side: 15 * t.scale))
        line.add(OAText(oaAttr(name, t.mono(13, .semibold), t.text), lines: 1), minWidth: 40)
        var label = spec.typeLabel(raw)
        if label == name {
            label = sch["allOf"] != nil ? "allOf" : sch["oneOf"] != nil ? "oneOf" : sch["anyOf"] != nil ? "anyOf" : (sch["type"]?.display ?? "object")
        }
        line.add(OAText(oaAttr(label, t.mono(11.5), t.secondaryText), lines: 1))
        if let desc = sch["description"]?.str, let first = desc.split(separator: "\n").first {
            line.add(OAText(oaAttr(String(first), t.font(12.5), t.tertiaryText), lines: 1), minWidth: 80)
        }
        let key = "schema:" + name
        let builder = self
        let d = OADisclosure(key: key, header: line, t: t, open: view.isOpen(key, default: false)) {
            let s = OAStack(insets: NSEdgeInsets(top: 10, left: 44, bottom: 16, right: 16))
            if let desc = sch["description"]?.str, !desc.isEmpty {
                s.add(OATextView(oaInline(desc, size: 13, color: builder.t.text, t: builder.t)), gap: 0)
            }
            s.add(builder.schemaTree(raw, key: key, fill: builder.insetFill), gap: 10)
            if let ex = builder.spec.example(raw), !ex.isNull {
                s.add(OACode(title: "Example", code: builder.spec.exampleText(ex), language: "json", t: builder.t, fill: builder.insetFill), gap: 10)
            }
            return s
        }
        d.padV = 7
        d.openSeparator = t.oaHairline
        view.register(d, model: true)
        return d
    }

    // MARK: Error

    static func errorBanner(title: String, message: String, t: ResolvedTheme) -> OABox {
        let c = t.caution
        let g = OAGroup(fill: c.withAlphaComponent(t.dark ? 0.12 : 0.06), stroke: c.withAlphaComponent(0.35), separator: .clear)
        g.radius = 10
        let body = OAStack()
        let head = OALine()
        head.spacing = 8
        head.add(OAIcon(oaSymbol("exclamationmark.triangle.fill", size: 12 * t.scale, color: c), side: 16 * t.scale))
        head.add(OAText(oaAttr(title, t.font(13, .semibold), t.text), lines: 1), minWidth: 40)
        head.addRight(OAText(oaAttr("OpenAPI", t.font(11, .medium), t.tertiaryText), lines: 1))
        body.add(head, gap: 0)
        if !message.isEmpty {
            body.add(OAPad(OATextView(oaInline(message, size: 12.5, color: t.secondaryText, t: t)),
                           NSEdgeInsets(top: 0, left: 24 * t.scale, bottom: 0, right: 0)), gap: 4)
        }
        g.add(OAPad(body, NSEdgeInsets(top: 10, left: 12, bottom: 11, right: 12)))
        return g
    }
}

// MARK: - Headless preview

@MainActor
enum OpenAPIPreview {
    /// `--render-openapi <spec-or-markdown> --out <png> [--width N] [--theme id] [--dark] [--expand]`
    static func run(_ args: [String]) -> Int32 {
        guard let input = args.first, !input.hasPrefix("--"), let out = CLI.option(args, "--out") else {
            FileHandle.standardError.write("usage: --render-openapi <spec> --out <png> [--width 900] [--theme id] [--dark] [--expand]\n".data(using: .utf8)!)
            return 2
        }
        _ = NSApplication.shared
        let url = URL(fileURLWithPath: input)
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            FileHandle.standardError.write("error: cannot read \(input)\n".data(using: .utf8)!)
            return 1
        }
        var source = text
        var info = ""
        if ["md", "markdown"].contains(url.pathExtension.lowercased()), let block = firstOpenAPIBlock(text) {
            source = block.body
            info = block.info
        }
        let width = CGFloat(CLI.option(args, "--width").flatMap(Double.init) ?? 900)
        let theme = CLI.theme(args)
        let view = OpenAPIBlockView(source: source, info: info,
                                    context: BlockContext(theme: theme, baseURL: url.deletingLastPathComponent()))
        if args.contains("--expand") { view.expandAllForPreview() }

        let pad: CGFloat = 28
        let h = view.height(forWidth: width - pad * 2)
        let canvas = PreviewCanvas(frame: CGRect(x: 0, y: 0, width: width, height: h + pad * 2))
        canvas.color = theme.background
        canvas.appearance = NSAppearance(named: theme.dark ? .darkAqua : .aqua)
        view.frame = CGRect(x: pad, y: pad, width: width - pad * 2, height: h)
        canvas.addSubview(view)

        let scale: CGFloat = 2
        guard let rep = canvas.bitmapImageRepForCachingDisplay(in: canvas.bounds),
              let hi = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(canvas.bounds.width * scale),
                                        pixelsHigh: Int(canvas.bounds.height * scale), bitsPerSample: 8, samplesPerPixel: 4,
                                        hasAlpha: true, isPlanar: false, colorSpaceName: rep.colorSpaceName,
                                        bytesPerRow: 0, bitsPerPixel: 0) else { return 1 }
        hi.size = canvas.bounds.size
        canvas.appearance?.performAsCurrentDrawingAppearance {
            canvas.cacheDisplay(in: canvas.bounds, to: hi)
        }
        guard let png = hi.representation(using: .png, properties: [:]) else { return 1 }
        do {
            try png.write(to: URL(fileURLWithPath: out))
        } catch {
            FileHandle.standardError.write("error: \(error.localizedDescription)\n".data(using: .utf8)!)
            return 1
        }
        print(out)
        return 0
    }

    private static func firstOpenAPIBlock(_ md: String) -> (info: String, body: String)? {
        let lines = md.components(separatedBy: "\n")
        guard let start = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("```openapi") }) else { return nil }
        let info = String(lines[start].trimmingCharacters(in: .whitespaces).dropFirst("```openapi".count))
        let end = lines[(start + 1)...].firstIndex { $0.trimmingCharacters(in: .whitespaces).hasPrefix("```") } ?? lines.count
        return (info, lines[(start + 1)..<end].joined(separator: "\n"))
    }

    private final class PreviewCanvas: NSView {
        var color: NSColor = .white
        override var isFlipped: Bool { true }
        override func draw(_ dirtyRect: NSRect) {
            color.setFill()
            bounds.fill()
        }
    }
}
