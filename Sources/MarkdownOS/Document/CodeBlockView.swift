import AppKit

/// A horizontal-only scroll view that hands vertical scrolling to the document.
final class HorizontalScrollView: NSScrollView {
    override func scrollWheel(with event: NSEvent) {
        if abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX) {
            nextResponder?.scrollWheel(with: event)
        } else {
            super.scrollWheel(with: event)
        }
    }
}

/// Small borderless button with an SF Symbol and optional title, with hover feedback.
final class ChipButton: NSButton {
    private var hovering = false { didSet { needsDisplay = true } }
    var tint: NSColor = .secondaryLabelColor { didSet { contentTintColor = tint; refreshTitle() } }
    var hoverFill: NSColor = .quaternaryLabelColor

    init(symbol: String, title: String = "", tooltip: String, target: AnyObject?, action: Selector?) {
        super.init(frame: .zero)
        isBordered = false
        bezelStyle = .regularSquare
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .medium))
        imagePosition = title.isEmpty ? .imageOnly : .imageLeading
        self.title = title
        toolTip = tooltip
        self.target = target
        self.action = action
        font = .systemFont(ofSize: 11.5, weight: .medium)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func refreshTitle() {
        guard !title.isEmpty else { return }
        attributedTitle = NSAttributedString(string: title, attributes: [.font: font ?? .systemFont(ofSize: 11.5), .foregroundColor: tint])
    }

    override var intrinsicContentSize: NSSize {
        let s = super.intrinsicContentSize
        return NSSize(width: s.width + (title.isEmpty ? 10 : 14), height: 22)
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }

    override func draw(_ dirtyRect: NSRect) {
        if hovering {
            hoverFill.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
        }
        super.draw(dirtyRect)
    }

    func flash(_ symbol: String = "checkmark", title newTitle: String? = nil) {
        let oldImage = image, oldTitle = title
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 11, weight: .semibold))
        if let newTitle, !oldTitle.isEmpty { title = newTitle; refreshTitle() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            self?.image = oldImage
            if !oldTitle.isEmpty { self?.title = oldTitle; self?.refreshTitle() }
        }
    }
}

/// Draws line numbers for the code text view, aligned with its line fragments.
final class LineNumberGutter: NSView {
    weak var textView: NSTextView?
    var color: NSColor = .tertiaryLabelColor
    var font: NSFont = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
    var topInset: CGFloat = 0

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let tv = textView, let lm = tv.layoutManager else { return }
        let ns = tv.string as NSString
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        var line = 1
        var start = 0
        while start < ns.length {
            let glyph = lm.glyphIndexForCharacter(at: start)
            let fragment = lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            let codeFont = tv.font ?? font
            let baseline = fragment.minY + ceil(codeFont.ascender)
            let label = "\(line)" as NSString
            let size = label.size(withAttributes: attrs)
            label.draw(at: CGPoint(x: bounds.width - size.width - 10, y: topInset + baseline - font.ascender), withAttributes: attrs)
            line += 1
            start = NSMaxRange(ns.lineRange(for: NSRange(location: start, length: 0)))
        }
    }
}

@MainActor
final class CodeBlockView: NSView, BlockView {
    var onHeightChange: (() -> Void)?
    let sourceText: String
    let code: String
    private let language: String
    private var context: BlockContext

    private let header = NSView()
    private let langLabel = NSTextField(labelWithString: "")
    private var copyButton: ChipButton!
    private var wrapButton: ChipButton!
    private let scroll = HorizontalScrollView()
    let textView = NSTextView()
    private let gutter = LineNumberGutter()
    private var wrap: Bool
    private let showNumbers: Bool
    /// Extra header button placed left of the wrap button (e.g. "show diagram").
    var accessory: ChipButton? {
        didSet {
            oldValue?.removeFromSuperview()
            if let accessory { header.addSubview(accessory); accessory.tint = context.theme.secondaryText; accessory.hoverFill = context.theme.surfaceStrong }
        }
    }

    private let headerHeight: CGFloat = 30
    private let pad: CGFloat = 12

    init(language: String, code: String, markdown: String, context: BlockContext) {
        self.language = language
        self.code = code
        self.sourceText = markdown
        self.context = context
        self.wrap = Prefs.wrap
        self.showNumbers = code.split(separator: "\n", omittingEmptySubsequences: false).count > 1
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.borderWidth = 1

        langLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        langLabel.stringValue = Self.displayName(language)
        copyButton = ChipButton(symbol: "doc.on.doc", title: "Copy", tooltip: "Copy code", target: self, action: #selector(copyCode))
        wrapButton = ChipButton(symbol: "text.word.spacing", tooltip: "Wrap lines", target: self, action: #selector(toggleWrap))
        header.addSubview(langLabel)
        header.addSubview(wrapButton)
        header.addSubview(copyButton)
        addSubview(header)

        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.isRichText = true
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = true
        scroll.hasVerticalScroller = false
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.horizontalScrollElasticity = .allowed
        scroll.verticalScrollElasticity = .none
        scroll.documentView = textView
        addSubview(scroll)
        gutter.textView = textView
        if showNumbers { addSubview(gutter) }
        apply(context)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    static func displayName(_ lang: String) -> String {
        let names = ["js": "JavaScript", "javascript": "JavaScript", "ts": "TypeScript", "typescript": "TypeScript", "tsx": "TSX", "jsx": "JSX",
                     "py": "Python", "python": "Python", "go": "Go", "golang": "Go", "rs": "Rust", "rust": "Rust", "swift": "Swift",
                     "sh": "Shell", "bash": "Bash", "zsh": "Zsh", "shell": "Shell", "console": "Console", "json": "JSON", "yaml": "YAML", "yml": "YAML",
                     "sql": "SQL", "diff": "Diff", "patch": "Diff", "html": "HTML", "xml": "XML", "css": "CSS", "java": "Java", "kotlin": "Kotlin", "kt": "Kotlin",
                     "c": "C", "cpp": "C++", "c++": "C++", "cs": "C#", "csharp": "C#", "rb": "Ruby", "ruby": "Ruby", "php": "PHP", "toml": "TOML",
                     "dockerfile": "Dockerfile", "makefile": "Makefile", "proto": "Protobuf", "graphql": "GraphQL", "lua": "Lua", "ini": "INI", "env": "Env", "markdown": "Markdown", "md": "Markdown", "http": "HTTP", "https": "HTTP", "rfc7230": "HTTP", "rfc9112": "HTTP"]
        if lang.isEmpty { return "Plain Text" }
        return names[lang.lowercased()] ?? lang.capitalized
    }

    func apply(_ context: BlockContext) {
        self.context = context
        let t = context.theme
        layer?.backgroundColor = t.surface.cgColor
        layer?.borderColor = t.border.cgColor
        langLabel.textColor = t.secondaryText
        for b in [copyButton!, wrapButton!] { b.tint = t.secondaryText; b.hoverFill = t.surfaceStrong }
        wrapButton.tint = wrap ? t.accent : t.secondaryText
        textView.textStorage?.setAttributedString(Highlighter.highlight(code, language: language, theme: t))
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 3
        textView.textStorage?.addAttribute(.paragraphStyle, value: p, range: NSRange(location: 0, length: textView.textStorage?.length ?? 0))
        textView.selectedTextAttributes = [.backgroundColor: t.accent.withAlphaComponent(0.22)]
        gutter.color = t.tertiaryText
        gutter.font = .monospacedDigitSystemFont(ofSize: t.codeSize * 0.88, weight: .regular)
        textView.font = t.codeFont
        needsLayout = true
    }

    private var gutterWidth: CGFloat {
        guard showNumbers else { return pad + 4 }
        let digits = max(2, String(code.split(separator: "\n", omittingEmptySubsequences: false).count).count)
        return CGFloat(digits) * context.theme.codeSize * 0.62 + 22
    }

    func height(forWidth width: CGFloat) -> CGFloat {
        let gw = gutterWidth
        let textWidth = width - gw - pad
        guard let tc = textView.textContainer, let lm = textView.layoutManager else { return 60 }
        if wrap {
            tc.widthTracksTextView = false
            tc.containerSize = CGSize(width: textWidth, height: CGFloat.greatestFiniteMagnitude)
            textView.isHorizontallyResizable = false
        } else {
            tc.widthTracksTextView = false
            tc.containerSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            textView.isHorizontallyResizable = true
        }
        lm.ensureLayout(for: tc)
        let used = lm.usedRect(for: tc)
        let textHeight = ceil(max(used.height, context.theme.codeFont.boundingRectForFont.height))
        let docWidth = wrap ? textWidth : max(textWidth, ceil(used.width) + pad)
        textView.frame = CGRect(x: 0, y: 0, width: docWidth, height: textHeight)

        header.frame = CGRect(x: 0, y: 0, width: width, height: headerHeight)
        langLabel.sizeToFit()
        langLabel.frame.origin = CGPoint(x: 14, y: (headerHeight - langLabel.frame.height) / 2)
        let cs = copyButton.intrinsicContentSize, ws = wrapButton.intrinsicContentSize
        copyButton.frame = CGRect(x: width - cs.width - 6, y: (headerHeight - cs.height) / 2, width: cs.width, height: cs.height)
        wrapButton.frame = CGRect(x: copyButton.frame.minX - ws.width - 2, y: copyButton.frame.minY, width: ws.width, height: ws.height)
        if let accessory {
            let s = accessory.intrinsicContentSize
            accessory.frame = CGRect(x: wrapButton.frame.minX - s.width - 2, y: copyButton.frame.minY, width: s.width, height: s.height)
        }

        let bodyTop = headerHeight + 4
        scroll.frame = CGRect(x: gw, y: bodyTop, width: width - gw, height: textHeight + pad)
        gutter.frame = CGRect(x: 0, y: bodyTop, width: gw - 8, height: textHeight + pad)
        gutter.needsDisplay = true
        return bodyTop + textHeight + pad + 2
    }

    override func draw(_ dirtyRect: NSRect) {
        // Hairline under the header.
        context.theme.border.withAlphaComponent(0.7).setFill()
        CGRect(x: 0, y: headerHeight, width: bounds.width, height: 1).fill()
    }

    @objc private func copyCode() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(code, forType: .string)
        copyButton.flash(title: "Copied")
    }

    @objc private func toggleWrap() {
        wrap.toggle()
        wrapButton.tint = wrap ? context.theme.accent : context.theme.secondaryText
        onHeightChange?()
    }

    // MARK: Terminal hooks

    func charIndex(at point: CGPoint) -> Int? {
        guard let lm = textView.layoutManager, let tc = textView.textContainer else { return nil }
        let p = textView.convert(point, from: self)
        guard p.y >= -2, p.y <= textView.bounds.height + 2 else { return nil }
        var fraction: CGFloat = 0
        let glyph = lm.glyphIndex(for: p, in: tc, fractionOfDistanceThroughGlyph: &fraction)
        let idx = lm.characterIndexForGlyph(at: glyph)
        return min((textView.string as NSString).length, idx + (fraction > 0.5 ? 1 : 0))
    }

    func substring(_ r: NSRange) -> String {
        let ns = textView.string as NSString
        return ns.substring(with: NSIntersectionRange(r, NSRange(location: 0, length: ns.length)))
    }

    func showSelection(_ r: NSRange?, theme: ResolvedTheme) {
        guard let lm = textView.layoutManager else { return }
        lm.removeTemporaryAttribute(.backgroundColor, forCharacterRange: NSRange(location: 0, length: (textView.string as NSString).length))
        if let r, r.length > 0 { lm.addTemporaryAttribute(.backgroundColor, value: theme.accent.withAlphaComponent(0.32), forCharacterRange: r) }
    }

    // MARK: Find

    func highlight(_ ranges: [NSRange], current: NSRange?, theme: ResolvedTheme) {
        guard let lm = textView.layoutManager else { return }
        lm.removeTemporaryAttribute(.backgroundColor, forCharacterRange: NSRange(location: 0, length: (textView.string as NSString).length))
        for r in ranges { lm.addTemporaryAttribute(.backgroundColor, value: theme.warning.withAlphaComponent(0.25), forCharacterRange: r) }
        if let current { lm.addTemporaryAttribute(.backgroundColor, value: theme.warning.withAlphaComponent(0.65), forCharacterRange: current) }
    }

    func rect(for range: NSRange) -> CGRect {
        guard let lm = textView.layoutManager, let tc = textView.textContainer else { return .zero }
        let r = lm.boundingRect(forGlyphRange: lm.glyphRange(forCharacterRange: range, actualCharacterRange: nil), in: tc)
        return convert(r, from: textView)
    }
}
