import AppKit

/// Flipped container that stacks block views in a centered reading column.
@MainActor
final class DocumentView: NSView {
    struct Entry {
        let view: NSView & BlockView
        let indent: CGFloat
        let lines: Range<Int>?
    }

    var entries: [Entry] = []
    var theme: ResolvedTheme
    var onMouseMoved: ((CGPoint) -> Void)?
    var onMouseExited: (() -> Void)?
    private(set) var columnRect: CGRect = .zero
    /// Bottom of the last block, without the padding that fills the window.
    private(set) var contentBottom: CGFloat = 0

    init(theme: ResolvedTheme) {
        self.theme = theme
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseMoved(with event: NSEvent) { onMouseMoved?(convert(event.locationInWindow, from: nil)) }
    override func mouseExited(with event: NSEvent) { onMouseExited?() }

    func setEntries(_ new: [Entry]) {
        let keep = Set(new.map { ObjectIdentifier($0.view) })
        for e in entries where !keep.contains(ObjectIdentifier(e.view)) { e.view.removeFromSuperview() }
        entries = new
        for e in entries where e.view.superview !== self { addSubview(e.view) }
        for e in entries {
            e.view.onHeightChange = { [weak self] in self?.relayout() }
        }
    }

    func relayout() {
        guard let width = enclosingScrollView?.contentView.bounds.width else { return }
        layoutBlocks(width: width)
    }

    /// Every block uses the same column so edges line up: a centered reading column,
    /// or the full window width.
    var fullWidth = Prefs.pageWidth == "full"

    func layoutBlocks(width: CGFloat) {
        let s = theme.scale
        let side = fullWidth ? max(24, min(48, width * 0.04)) : max(28, min(72, width * 0.07))
        let column = fullWidth ? width - side * 2 : min(840 * s, width - side * 2)
        let columnX = (width - column) / 2
        columnRect = CGRect(x: columnX, y: 0, width: column, height: 0)
        var y: CGFloat = 36
        for (i, e) in entries.enumerated() {
            let w = column - e.indent
            let x = columnX + e.indent
            let h = e.view.height(forWidth: w)
            e.view.frame = CGRect(x: x, y: y, width: w, height: h)
            y += h
            if i < entries.count - 1 { y += gap(after: e, before: entries[i + 1]) }
        }
        contentBottom = y
        let scrollHeight = enclosingScrollView?.contentView.bounds.height ?? 0
        frame.size = CGSize(width: width, height: max(y + 140, scrollHeight))
        columnRect.size.height = frame.height
        needsDisplay = true
    }

    private func gap(after a: Entry, before b: Entry) -> CGFloat {
        let base = 18 * theme.scale
        if a.view is RichTextBlockView || b.view is RichTextBlockView { return base }
        return base + 4
    }

    override func draw(_ dirtyRect: NSRect) {
        theme.background.setFill()
        dirtyRect.fill()
    }
}

/// Shows one document with native views: text runs, code, tables, diagrams, math, OpenAPI.
@MainActor
final class DocumentController: NSViewController {
    var onOutline: (([OutlineItem]) -> Void)?
    var onActiveHeading: ((String?) -> Void)?
    var onOpenLocal: ((URL, String?) -> Void)?
    /// Called after the theme or appearance was applied, so the window chrome can follow.
    var onThemeApplied: (() -> Void)?

    private let scroll = NSScrollView()
    private var docView: DocumentView!
    private var fileURL: URL?
    private var text = ""
    private var bodyLines: [String] = []
    private var headingPositions: [(String, CGFloat)] = []
    private var activeID: String?
    private var cachedBlocks: [String: NSView & BlockView] = [:]
    private let gutterButton = ChipButton(symbol: "doc.on.doc", tooltip: "Copy block as Markdown", target: nil, action: nil)
    private var gutterMarkdown: String?
    private var emptyLabel: NSTextField?
    private var lastWidth: CGFloat = 0
    let findBar = FindBar()

    // MARK: View

    override func loadView() {
        let container = AppearanceView(frame: CGRect(x: 0, y: 0, width: 900, height: 700))
        container.onAppearanceChange = { [weak self] in self?.reapplyTheme() }
        docView = DocumentView(theme: ThemeStore.resolved())
        scroll.documentView = docView
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = true
        scroll.contentView.postsBoundsChangedNotifications = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(scroll)
        findBar.translatesAutoresizingMaskIntoConstraints = false
        findBar.isHidden = true
        container.addSubview(findBar)
        NSLayoutConstraint.activate([
            findBar.topAnchor.constraint(equalTo: container.safeAreaLayoutGuide.topAnchor),
            findBar.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            findBar.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: container.safeAreaLayoutGuide.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        view = container

        gutterButton.target = self
        gutterButton.action = #selector(copyGutterBlock)
        gutterButton.isHidden = true
        docView.addSubview(gutterButton)
        docView.onMouseMoved = { [weak self] p in self?.updateGutter(at: p) }
        docView.onMouseExited = { [weak self] in self?.gutterButton.isHidden = true }

        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        NotificationCenter.default.addObserver(self, selector: #selector(frameChanged), name: NSView.frameDidChangeNotification, object: scroll)
        NotificationCenter.default.addObserver(self, selector: #selector(themeChanged), name: .themeChanged, object: nil)
        scroll.postsFrameChangedNotifications = true
        findBar.controller = self
        applyChrome()
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        let w = scroll.contentView.bounds.width
        if abs(w - lastWidth) > 0.5 {
            lastWidth = w
            relayout()
        }
    }

    @objc private func frameChanged() { viewDidLayout() }

    /// Fixed theme for headless rendering; nil follows the app setting.
    var themeOverride: Theme?
    /// Show the raw source instead of the rendered document.
    var showSource = false {
        didSet { if oldValue != showSource, fileURL != nil { build(keepY: 0) } }
    }

    /// Fixed page width mode for headless rendering; nil follows the app setting.
    var fullWidthOverride: Bool?

    /// Fixed text scale for headless rendering; nil follows the app setting.
    var scaleOverride: CGFloat?

    private var theme: ResolvedTheme {
        let live = ThemeStore.resolved(for: view)
        let scale = scaleOverride ?? live.scale
        return (themeOverride ?? ThemeStore.current).resolved(dark: live.dark, fontScale: scale)
    }

    /// The laid-out document view, for headless export.
    var documentView: NSView { docView }

    /// Headings of the current document with their y offset in the document view.
    private(set) var outlineItems: [OutlineItem] = []
    func headingY(_ id: String) -> CGFloat? { headingPositions.first { $0.0 == id }?.1 }

    /// Document-view y offsets of every case-insensitive match of `needle`, in reading order.
    func matchOffsets(_ needle: String) -> [CGFloat] {
        guard !needle.isEmpty else { return [] }
        var out: [CGFloat] = []
        for (view, text) in searchables() {
            let ns = text as NSString
            var r = NSRange(location: 0, length: ns.length)
            while true {
                let m = ns.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive], range: r)
                if m.location == NSNotFound { break }
                var rect = CGRect.zero
                if let rich = view as? RichTextBlockView { rect = rich.convert(rich.rect(for: m), to: docView) }
                if let code = view as? CodeBlockView { rect = code.convert(code.rect(for: m), to: docView) }
                out.append(rect.minY)
                r = NSRange(location: NSMaxRange(m), length: ns.length - NSMaxRange(m))
            }
        }
        for e in docView.entries {
            guard let table = e.view as? TableBlockView else { continue }
            out += table.matchOffsets(needle).map { table.frame.minY + $0 }
        }
        return out.sorted()
    }

    /// Highlights every match (and the current one) for headless rendering.
    func highlightMatches(_ needle: String, currentY: CGFloat?) {
        for (view, text) in searchables() {
            let ns = text as NSString
            var ranges: [NSRange] = []
            var r = NSRange(location: 0, length: ns.length)
            while !needle.isEmpty {
                let m = ns.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive], range: r)
                if m.location == NSNotFound { break }
                ranges.append(m)
                r = NSRange(location: NSMaxRange(m), length: ns.length - NSMaxRange(m))
            }
            var current: NSRange?
            if let currentY {
                current = ranges.first { m in
                    let rect: CGRect
                    if let rich = view as? RichTextBlockView { rect = rich.convert(rich.rect(for: m), to: docView) }
                    else if let code = view as? CodeBlockView { rect = code.convert(code.rect(for: m), to: docView) }
                    else { return false }
                    return abs(rect.minY - currentY) < 0.5
                }
            }
            highlight(view: view, ranges: ranges, current: current)
        }
    }

    // MARK: Terminal hooks (document coordinates)

    struct Unit {
        let rect: CGRect
        let markdown: String
        let view: NSView
    }

    /// Every copyable block in reading order: each paragraph, heading, list, quote,
    /// code block, table, diagram and so on.
    func units() -> [Unit] {
        var out: [Unit] = []
        for e in docView.entries {
            if let rich = e.view as? RichTextBlockView {
                for (r, lines) in rich.blockRects() {
                    out.append(Unit(rect: rich.convert(r, to: docView).insetBy(dx: -6, dy: -3), markdown: rich.markdown(for: lines), view: rich))
                }
            } else {
                out.append(Unit(rect: e.view.frame, markdown: e.view.sourceText.isEmpty ? "" : e.view.sourceText, view: e.view))
            }
        }
        return out.filter { !$0.markdown.isEmpty }
    }

    /// The text view (rich run or code block) and character index under a document point.
    func textHit(_ p: CGPoint) -> (NSView, Int)? {
        for e in docView.entries where e.view.frame.insetBy(dx: -4, dy: -4).contains(p) {
            let local = e.view.convert(p, from: docView)
            if let rich = e.view as? RichTextBlockView, let i = rich.charIndex(at: local) { return (rich, i) }
            if let code = e.view as? CodeBlockView, let i = code.charIndex(at: local) { return (code, i) }
        }
        return nil
    }

    func link(at p: CGPoint) -> Any? {
        for e in docView.entries where e.view.frame.contains(p) {
            if let rich = e.view as? RichTextBlockView { return rich.link(at: e.view.convert(p, from: docView)) }
        }
        return nil
    }

    func diagram(at p: CGPoint) -> DiagramBlockView? {
        docView.entries.first { $0.view.frame.contains(p) }?.view as? DiagramBlockView
    }

    func select(_ view: NSView?, _ range: NSRange?) {
        let t = theme
        for e in docView.entries {
            let r = e.view === view ? range : nil
            (e.view as? RichTextBlockView)?.showSelection(r, theme: t)
            (e.view as? CodeBlockView)?.showSelection(r, theme: t)
        }
    }

    func text(in view: NSView, _ range: NSRange) -> String {
        if let rich = view as? RichTextBlockView { return rich.substring(range) }
        if let code = view as? CodeBlockView { return code.substring(range) }
        return ""
    }

    /// Follows a link the way the desktop does; local files go to `onOpenLocal`.
    func followLink(_ link: Any) { follow(link) }

    /// Scrolls the hidden view to `rect` before a headless capture, so views that only
    /// build what is on screen (table rows) exist for that area.
    func prepareCapture(_ rect: CGRect) {
        scroll.contentView.scroll(to: CGPoint(x: 0, y: rect.minY - scroll.contentInsets.top))
        scroll.reflectScrolledClipView(scroll.contentView)
        for e in docView.entries where e.view.frame.intersects(rect) {
            e.view.layoutSubtreeIfNeeded()
            if let table = e.view as? TableBlockView { table.prepareForCapture() }
        }
    }

    /// Height of the actual content, for exports that should not include window padding.
    var contentHeight: CGFloat { docView.contentBottom + 36 }

    private func applyChrome() {
        let t = theme
        scroll.backgroundColor = t.background
        docView.theme = t
        gutterButton.tint = t.tertiaryText
        gutterButton.hoverFill = t.surfaceStrong
        findBar.apply(t)
    }

    // MARK: Showing documents

    func show(text: String, fileURL: URL) {
        loadViewIfNeeded()
        let sameFile = fileURL == self.fileURL
        if sameFile && text == self.text { return }
        let keepY = sameFile ? scrollOffset : 0
        self.fileURL = fileURL
        self.text = text
        build(keepY: keepY)
    }

    func showEmpty(title: String) {
        loadViewIfNeeded()
        fileURL = nil
        text = ""
        docView.setEntries([])
        cachedBlocks = [:]
        let label = emptyLabel ?? NSTextField(labelWithString: "")
        emptyLabel = label
        label.alignment = .center
        let t = theme
        let s = NSMutableAttributedString(string: title + "\n", attributes: [.font: t.font(20, .semibold), .foregroundColor: t.text])
        s.append(NSAttributedString(string: "Choose a file in the sidebar, or press ⌘O.", attributes: [.font: t.font(13), .foregroundColor: t.secondaryText]))
        let p = NSMutableParagraphStyle(); p.alignment = .center; p.lineSpacing = 6
        s.addAttribute(.paragraphStyle, value: p, range: NSRange(location: 0, length: s.length))
        label.attributedStringValue = s
        if label.superview == nil { docView.addSubview(label) }
        relayout()
        onOutline?([])
    }

    func showError(_ message: String) {
        showEmpty(title: message)
    }

    private func build(keepY: CGFloat) {
        emptyLabel?.removeFromSuperview()
        emptyLabel = nil
        let t = theme
        let ctx = BlockContext(theme: t, baseURL: fileURL?.deletingLastPathComponent())
        docView.fullWidth = fullWidthOverride ?? (Prefs.pageWidth == "full")
        let ext = fileURL?.pathExtension.lowercased() ?? "md"
        var entries: [DocumentView.Entry] = []
        var outline: [OutlineItem] = []
        var reused: [String: NSView & BlockView] = [:]

        func reuse(_ key: String, _ make: () -> NSView & BlockView) -> NSView & BlockView {
            if let v = cachedBlocks[key] { v.apply(ctx); reused[key] = v; return v }
            let v = make()
            reused[key] = v
            return v
        }

        if showSource {
            bodyLines = text.components(separatedBy: "\n")
            let lang = ["yaml", "yml", "json"].contains(ext) ? (ext == "json" ? "json" : "yaml") : "markdown"
            let v = CodeBlockView(language: lang, code: text, markdown: text, context: ctx)
            entries.append(.init(view: v, indent: 0, lines: nil))
            outline = []
        } else if ["yaml", "yml", "json"].contains(ext) {
            bodyLines = text.components(separatedBy: "\n")
            let isSpec = text.range(of: #"(?m)^\s*"?(openapi|swagger)"?\s*:"#, options: .regularExpression) != nil
            if isSpec {
                let v = reuse("openapi|" + text) { OpenAPIBlockView(source: text, info: "", context: ctx) }
                entries.append(.init(view: v, indent: 0, lines: nil))
            } else {
                let v = CodeBlockView(language: ext == "json" ? "json" : "yaml", code: text, markdown: text, context: ctx)
                entries.append(.init(view: v, indent: 0, lines: nil))
            }
        } else {
            let doc = MarkdownRenderer(theme: t, baseURL: ctx.baseURL).render(text)
            bodyLines = doc.bodyLines
            outline = doc.headings.map { OutlineItem(id: $0.id, level: $0.level, text: $0.text) }
            for block in doc.blocks {
                switch block {
                case let .rich(s, indent):
                    entries.append(.init(view: RichTextBlockView(s, bodyLines: bodyLines, context: ctx), indent: indent, lines: nil))
                case let .code(lang, code, lines, indent):
                    entries.append(.init(view: CodeBlockView(language: lang, code: code, markdown: markdown(lines), context: ctx), indent: indent, lines: lines))
                case let .diagram(lang, source, lines, indent):
                    let v = reuse("diagram|\(lang)|\(source)") { DiagramBlockView(language: lang, source: source, markdown: markdown(lines), context: ctx) }
                    entries.append(.init(view: v, indent: indent, lines: lines))
                case let .openapi(info, source, lines, indent):
                    let v = reuse("openapi|\(info)|\(source)") { CardBlockView(OpenAPIBlockView(source: source, info: info, context: ctx), context: ctx) }
                    entries.append(.init(view: v, indent: indent, lines: lines))
                case let .math(latex, lines, indent):
                    entries.append(.init(view: MathBlockView(latex: latex, markdown: markdown(lines), context: ctx), indent: indent, lines: lines))
                case let .table(content, lines, indent):
                    entries.append(.init(view: TableBlockView(content, markdown: markdown(lines), context: ctx), indent: indent, lines: lines))
                case let .frontMatter(pairs, raw):
                    entries.append(.init(view: FrontMatterView(pairs: pairs, raw: raw, context: ctx), indent: 0, lines: nil))
                }
            }
        }
        cachedBlocks = reused
        for e in entries { if let rich = e.view as? RichTextBlockView { rich.textView.onLink = { [weak self] link in self?.follow(link) } } }
        docView.setEntries(entries)
        docView.addSubview(gutterButton, positioned: .above, relativeTo: nil)
        relayout()
        setScrollOffset(keepY, animated: false)
        outlineItems = outline
        onOutline?(outline)
        activeID = nil
        scrolled()
        findBar.documentChanged()
    }

    private func markdown(_ lines: Range<Int>) -> String {
        let lo = max(0, lines.lowerBound), hi = min(bodyLines.count, lines.upperBound)
        return lo < hi ? bodyLines[lo..<hi].joined(separator: "\n") : ""
    }

    private func relayout() {
        guard docView != nil else { return }
        docView.layoutBlocks(width: scroll.contentView.bounds.width)
        if let label = emptyLabel {
            let size = label.fittingSize
            label.frame = CGRect(x: (docView.bounds.width - size.width) / 2, y: max(80, scroll.contentView.bounds.height * 0.38), width: size.width, height: size.height)
        }
        recomputeHeadingPositions()
    }

    func reapplyTheme() {
        guard isViewLoaded else { return }
        applyChrome()
        onThemeApplied?()
        guard fileURL != nil else { return }
        build(keepY: scrollOffset)
    }

    @objc private func themeChanged() { reapplyTheme() }

    // MARK: Headings and scrolling

    private func recomputeHeadingPositions() {
        headingPositions = []
        for e in docView.entries {
            guard let rich = e.view as? RichTextBlockView else { continue }
            for (id, y) in rich.headingOffsets() { headingPositions.append((id, rich.frame.minY + y)) }
        }
    }

    @objc private func scrolled() {
        gutterButton.isHidden = true
        let top = scrollOffset + 90
        var current = headingPositions.first?.0
        for (id, y) in headingPositions {
            if y <= top { current = id } else { break }
        }
        let bottom = scroll.contentView.bounds.maxY
        if bottom >= docView.frame.height - 150, let last = headingPositions.last, last.1 > scroll.contentView.bounds.minY {
            current = last.0
        }
        if current != activeID {
            activeID = current
            onActiveHeading?(current)
        }
    }

    func scrollTo(heading id: String) {
        guard let y = headingPositions.first(where: { $0.0 == id || $0.0 == MarkdownRenderer.slug(id) })?.1 else { return }
        setScrollOffset(y - 20, animated: true)
    }

    /// Scroll position measured from the top of the document, independent of the
    /// toolbar inset the scroll view adds above it.
    private var scrollOffset: CGFloat {
        scroll.contentView.bounds.origin.y + scroll.contentInsets.top
    }

    private func setScrollOffset(_ offset: CGFloat, animated: Bool) {
        let inset = scroll.contentInsets.top
        let maxOffset = max(0, docView.frame.height - scroll.contentView.bounds.height + inset)
        let target = CGPoint(x: 0, y: min(max(0, offset), maxOffset) - inset)
        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.25
                ctx.allowsImplicitAnimation = true
                scroll.contentView.animator().setBoundsOrigin(target)
            }
        } else {
            scroll.contentView.scroll(to: target)
        }
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    // MARK: Links

    private func follow(_ link: Any) {
        let raw: String
        if let url = link as? URL { raw = url.absoluteString } else if let s = link as? String { raw = s } else { return }
        if raw.hasPrefix("#") {
            scrollTo(heading: String(raw.dropFirst()).removingPercentEncoding ?? String(raw.dropFirst()))
            return
        }
        if let url = URL(string: raw), let scheme = url.scheme, ["http", "https", "mailto", "tel"].contains(scheme.lowercased()) {
            NSWorkspace.shared.open(url)
            return
        }
        var path = raw
        var anchor: String?
        if let hash = raw.firstIndex(of: "#") {
            anchor = String(raw[raw.index(after: hash)...]).removingPercentEncoding
            path = String(raw[..<hash])
        }
        path = path.removingPercentEncoding ?? path
        if path.hasPrefix("file://") { path = URL(string: path)?.path ?? path }
        let url: URL
        if path.hasPrefix("/") { url = URL(fileURLWithPath: path) }
        else if path.hasPrefix("~/") { url = URL(fileURLWithPath: NSString(string: path).expandingTildeInPath) }
        else if let base = fileURL?.deletingLastPathComponent() { url = base.appendingPathComponent(path).standardizedFileURL }
        else { return }
        if url == fileURL, let anchor { scrollTo(heading: anchor); return }
        onOpenLocal?(url, anchor)
    }

    // MARK: Block copy gutter

    private func updateGutter(at p: CGPoint) {
        guard let entry = docView.entries.first(where: { $0.view.frame.insetBy(dx: -60, dy: 0).contains(p) }) else {
            gutterButton.isHidden = true
            return
        }
        var rect: CGRect
        var md: String
        if let rich = entry.view as? RichTextBlockView {
            let local = rich.convert(p, from: docView)
            guard let (r, lines) = rich.block(at: CGPoint(x: max(0, min(local.x, rich.bounds.width - 1)), y: local.y)) else {
                gutterButton.isHidden = true
                return
            }
            rect = rich.convert(r, to: docView)
            md = rich.markdown(for: lines)
        } else {
            rect = entry.view.frame
            md = entry.view.sourceText
        }
        guard !md.isEmpty else { gutterButton.isHidden = true; return }
        gutterMarkdown = md
        let size = CGSize(width: 24, height: 22)
        let x = docView.columnRect.minX - size.width - 12
        gutterButton.frame = CGRect(x: max(4, min(x, rect.minX - size.width - 12)), y: rect.minY + (entry.view is RichTextBlockView ? 0 : 6), width: size.width, height: size.height)
        gutterButton.isHidden = false
    }

    @objc private func copyGutterBlock() {
        guard let md = gutterMarkdown else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(md, forType: .string)
        gutterButton.flash()
    }

    // MARK: Print and export

    func printDocument() {
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        info.isHorizontallyCentered = true
        NSPrintOperation(view: docView, printInfo: info).run()
    }

    func exportPDF() {
        guard let window = view.window else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = (fileURL?.deletingPathExtension().lastPathComponent ?? "Document") + ".pdf"
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url, let self else { return }
            try? self.docView.dataWithPDF(inside: self.docView.bounds).write(to: url)
        }
    }

    // MARK: Find

    func showFindBar() {
        loadViewIfNeeded()
        findBar.isHidden = false
        findBar.focus()
    }

    func searchables() -> [(NSView, String)] {
        docView.entries.compactMap { e in
            if let r = e.view as? RichTextBlockView { return (r, r.plainText) }
            if let c = e.view as? CodeBlockView { return (c, c.code) }
            return nil
        }
    }

    func highlight(view: NSView, ranges: [NSRange], current: NSRange?) {
        if let r = view as? RichTextBlockView { r.highlight(ranges, current: current, theme: theme) }
        if let c = view as? CodeBlockView { c.highlight(ranges, current: current, theme: theme) }
    }

    func reveal(view: NSView, range: NSRange) {
        var rect: CGRect = .zero
        if let r = view as? RichTextBlockView { rect = r.convert(r.rect(for: range), to: docView) }
        if let c = view as? CodeBlockView { rect = c.convert(c.rect(for: range), to: docView) }
        let visible = scroll.contentView.bounds
        if !visible.insetBy(dx: 0, dy: 60).contains(rect) {
            let y = min(max(0, rect.midY - visible.height / 3), max(0, docView.frame.height - visible.height))
            scroll.contentView.scroll(to: CGPoint(x: 0, y: y))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
    }
}

/// Root view that reports appearance changes (light/dark) so the document can re-theme.
final class AppearanceView: NSView {
    var onAppearanceChange: (() -> Void)?
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChange?()
    }
}
