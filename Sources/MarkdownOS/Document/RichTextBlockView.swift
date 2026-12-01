import AppKit

/// Draws the decorations plain attributed text cannot: rounded inline-code chips,
/// blockquote bars, alert panels and horizontal rules.
final class DecoratingLayoutManager: NSLayoutManager {
    var theme: ResolvedTheme?

    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
        guard let theme, let storage = textStorage, let container = textContainers.first,
              let ctx = NSGraphicsContext.current?.cgContext else { return }
        let chars = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        let width = container.size.width

        // Alert panels and quote bars, per paragraph run.
        storage.enumerateAttribute(.mdQuote, in: chars) { value, range, _ in
            guard let tag = value as? String, let depth = tag.split(separator: ":").last.flatMap({ Int($0) }) else { return }
            let glyphs = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            var box = CGRect.null
            enumerateLineFragments(forGlyphRange: glyphs) { rect, used, _, _, _ in
                box = box.union(CGRect(x: rect.minX, y: used.minY, width: rect.width, height: used.height))
            }
            guard !box.isNull else { return }
            box = box.offsetBy(dx: origin.x, dy: origin.y)
            let alert = storage.attribute(.mdAlert, at: range.location, effectiveRange: nil) as? String
            if let alert {
                let color = Self.alertColor(alert, theme)
                let panel = CGRect(x: origin.x, y: box.minY - 8, width: width, height: box.height + 16)
                ctx.saveGState()
                ctx.addPath(CGPath(roundedRect: panel, cornerWidth: 8, cornerHeight: 8, transform: nil))
                ctx.setFillColor(color.withAlphaComponent(theme.dark ? 0.12 : 0.07).cgColor)
                ctx.fillPath()
                ctx.addPath(CGPath(roundedRect: CGRect(x: panel.minX, y: panel.minY, width: 3, height: panel.height),
                                   cornerWidth: 1.5, cornerHeight: 1.5, transform: nil))
                ctx.setFillColor(color.cgColor)
                ctx.fillPath()
                ctx.restoreGState()
            } else {
                for level in 0..<depth {
                    let bar = CGRect(x: origin.x + CGFloat(level) * 18, y: box.minY, width: 3, height: box.height)
                    ctx.saveGState()
                    ctx.addPath(CGPath(roundedRect: bar, cornerWidth: 1.5, cornerHeight: 1.5, transform: nil))
                    ctx.setFillColor(theme.border.cgColor)
                    ctx.fillPath()
                    ctx.restoreGState()
                }
            }
        }

        // Horizontal rules.
        storage.enumerateAttribute(.mdRule, in: chars) { value, range, _ in
            guard value != nil else { return }
            let glyphs = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            enumerateLineFragments(forGlyphRange: glyphs) { rect, _, _, _, stop in
                let y = (origin.y + rect.midY).rounded() + 0.5
                ctx.saveGState()
                ctx.setStrokeColor(theme.border.cgColor)
                ctx.setLineWidth(1)
                ctx.move(to: CGPoint(x: origin.x, y: y))
                ctx.addLine(to: CGPoint(x: origin.x + width, y: y))
                ctx.strokePath()
                ctx.restoreGState()
                stop.pointee = true
            }
        }

        // Inline code chips.
        storage.enumerateAttribute(.mdInlineCode, in: chars) { value, range, _ in
            guard value != nil else { return }
            let glyphs = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: container) { rect, _ in
                let r = rect.offsetBy(dx: origin.x, dy: origin.y).insetBy(dx: -3, dy: 0.5)
                ctx.saveGState()
                ctx.addPath(CGPath(roundedRect: r, cornerWidth: 4, cornerHeight: 4, transform: nil))
                ctx.setFillColor(theme.surfaceStrong.cgColor)
                ctx.fillPath()
                ctx.restoreGState()
            }
        }
    }

    static func alertColor(_ kind: String, _ theme: ResolvedTheme) -> NSColor {
        switch kind {
        case "tip": return theme.tip
        case "important": return theme.important
        case "warning": return theme.warning
        case "caution": return theme.caution
        default: return theme.note
        }
    }
}

/// Non-editable text view that does not grab the scroll wheel or draw a background.
final class DocumentTextView: NSTextView {
    var onLink: ((Any) -> Void)?

    override func clicked(onLink link: Any, at charIndex: Int) {
        onLink?(link)
    }

    override var acceptsFirstResponder: Bool { true }
}

/// A run of paragraphs, headings, lists and quotes in one selectable text view.
@MainActor
final class RichTextBlockView: NSView, BlockView {
    var onHeightChange: (() -> Void)?
    let textView: DocumentTextView
    private let layout = DecoratingLayoutManager()
    private let storage: NSTextStorage
    private let container: NSTextContainer
    private(set) var sourceText: String = ""
    private let bodyLines: [String]

    init(_ text: NSAttributedString, bodyLines: [String], context: BlockContext) {
        self.bodyLines = bodyLines
        storage = NSTextStorage(attributedString: text)
        container = NSTextContainer(size: CGSize(width: 600, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.widthTracksTextView = false
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        layout.theme = context.theme
        textView = DocumentTextView(frame: .zero, textContainer: container)
        super.init(frame: .zero)
        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.textContainerInset = .zero
        textView.isVerticallyResizable = false
        textView.isHorizontallyResizable = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.displaysLinkToolTips = true
        addSubview(textView)
        apply(context)
        sourceText = text.string
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    func apply(_ context: BlockContext) {
        layout.theme = context.theme
        textView.linkTextAttributes = [
            .foregroundColor: context.theme.accent,
            .cursor: NSCursor.pointingHand,
        ]
        textView.selectedTextAttributes = [.backgroundColor: context.theme.accent.withAlphaComponent(0.22)]
        needsDisplay = true
        textView.needsDisplay = true
    }

    func height(forWidth width: CGFloat) -> CGFloat {
        container.size = CGSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        layout.ensureLayout(for: container)
        let used = layout.usedRect(for: container)
        let h = ceil(used.height) + 12
        textView.frame = CGRect(x: 0, y: 0, width: width, height: h)
        return h
    }

    // MARK: Geometry for the document

    /// Y offsets (in this view) of the headings it contains, keyed by heading id.
    func headingOffsets() -> [(String, CGFloat)] {
        var out: [(String, CGFloat)] = []
        storage.enumerateAttribute(.mdHeading, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            guard let id = value as? String else { return }
            let glyphs = layout.glyphRange(forCharacterRange: NSRange(location: range.location, length: 1), actualCharacterRange: nil)
            let rect = layout.boundingRect(forGlyphRange: glyphs, in: container)
            out.append((id, rect.minY))
        }
        return out
    }

    /// The markdown block under a point (in this view): its rect and source lines.
    func block(at point: CGPoint) -> (CGRect, Range<Int>)? {
        guard storage.length > 0 else { return nil }
        var fraction: CGFloat = 0
        let glyph = layout.glyphIndex(for: point, in: container, fractionOfDistanceThroughGlyph: &fraction)
        let char = layout.characterIndexForGlyph(at: glyph)
        guard char < storage.length else { return nil }
        var range = NSRange()
        guard let value = storage.attribute(.mdBlockLines, at: char, longestEffectiveRange: &range, in: NSRange(location: 0, length: storage.length)) as? String else { return nil }
        let parts = value.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2 else { return nil }
        let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        var rect = CGRect.null
        layout.enumerateLineFragments(forGlyphRange: glyphs) { r, _, _, _, _ in rect = rect.union(r) }
        guard !rect.isNull, point.y >= rect.minY - 2, point.y <= rect.maxY + 2 else { return nil }
        return (rect, parts[0]..<parts[1])
    }

    func markdown(for lines: Range<Int>) -> String {
        let lo = max(0, lines.lowerBound), hi = min(bodyLines.count, lines.upperBound)
        guard lo < hi else { return "" }
        return bodyLines[lo..<hi].joined(separator: "\n").trimmingCharacters(in: .newlines)
    }

    // MARK: Terminal hooks

    /// Character index under a point (in this view), or nil when outside the text.
    func charIndex(at point: CGPoint) -> Int? {
        guard storage.length > 0 else { return nil }
        var fraction: CGFloat = 0
        let glyph = layout.glyphIndex(for: point, in: container, fractionOfDistanceThroughGlyph: &fraction)
        let line = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        guard point.y >= line.minY - 2, point.y <= line.maxY + 2 else { return nil }
        let idx = layout.characterIndexForGlyph(at: glyph)
        return min(storage.length, idx + (fraction > 0.5 ? 1 : 0))
    }

    func link(at point: CGPoint) -> Any? {
        guard let i = charIndex(at: point), i < storage.length else { return nil }
        return storage.attribute(.link, at: i, effectiveRange: nil)
    }

    /// Rects (in this view) and source lines of every markdown block in the run.
    func blockRects() -> [(CGRect, Range<Int>)] {
        var out: [(CGRect, Range<Int>)] = []
        storage.enumerateAttribute(.mdBlockLines, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            guard let v = value as? String else { return }
            let parts = v.split(separator: ":").compactMap { Int($0) }
            guard parts.count == 2 else { return }
            let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            var rect = CGRect.null
            layout.enumerateLineFragments(forGlyphRange: glyphs) { _, used, _, _, _ in rect = rect.union(used) }
            if !rect.isNull { out.append((rect, parts[0]..<parts[1])) }
        }
        return out
    }

    func substring(_ r: NSRange) -> String {
        let ns = storage.string as NSString
        let clamped = NSIntersectionRange(r, NSRange(location: 0, length: ns.length))
        return ns.substring(with: clamped)
    }

    func showSelection(_ r: NSRange?, theme: ResolvedTheme) {
        layout.removeTemporaryAttribute(.underlineColor, forCharacterRange: NSRange(location: 0, length: storage.length))
        layout.removeTemporaryAttribute(.backgroundColor, forCharacterRange: NSRange(location: 0, length: storage.length))
        if let r, r.length > 0 {
            layout.addTemporaryAttribute(.backgroundColor, value: theme.accent.withAlphaComponent(0.32), forCharacterRange: r)
        }
    }

    // MARK: Find

    var plainText: String { storage.string }

    func highlight(_ ranges: [NSRange], current: NSRange?, theme: ResolvedTheme) {
        let all = NSRange(location: 0, length: storage.length)
        layout.removeTemporaryAttribute(.backgroundColor, forCharacterRange: all)
        for r in ranges {
            layout.addTemporaryAttribute(.backgroundColor, value: theme.warning.withAlphaComponent(0.25), forCharacterRange: r)
        }
        if let current {
            layout.addTemporaryAttribute(.backgroundColor, value: theme.warning.withAlphaComponent(0.65), forCharacterRange: current)
        }
    }

    func rect(for range: NSRange) -> CGRect {
        let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        return layout.boundingRect(forGlyphRange: glyphs, in: container)
    }
}
