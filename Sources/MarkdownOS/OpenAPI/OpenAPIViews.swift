import AppKit

// MARK: - Theme helpers

extension ResolvedTheme {
    func oaMethodColor(_ m: String) -> NSColor {
        switch m.lowercased() {
        case "get": return note
        case "post": return tip
        case "put": return warning
        case "patch": return important
        case "delete": return caution
        default: return secondaryText
        }
    }

    func oaStatusColor(_ code: String) -> NSColor {
        switch code.first {
        case "2": return tip
        case "3": return note
        case "4": return warning
        case "5": return caution
        default: return secondaryText
        }
    }

    func oaTint(_ c: NSColor) -> NSColor { c.withAlphaComponent(dark ? 0.2 : 0.11) }
    var oaHairline: NSColor { border.withAlphaComponent(dark ? 0.9 : 1) }
}

func oaAttr(_ s: String, _ font: NSFont, _ color: NSColor, kern: CGFloat = 0, strike: Bool = false) -> NSAttributedString {
    var a: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
    if kern != 0 { a[.kern] = kern }
    if strike { a[.strikethroughStyle] = NSUnderlineStyle.single.rawValue; a[.strikethroughColor] = color }
    return NSAttributedString(string: s, attributes: a)
}

/// Inline Markdown-ish text: paragraphs, bullet lines, **bold** and `code`.
@MainActor
func oaInline(_ text: String, size: CGFloat, color: NSColor, t: ResolvedTheme) -> NSAttributedString {
    let out = NSMutableAttributedString()
    let font = t.font(size)
    let bold = t.font(size, .semibold)
    let mono = t.mono(size * 0.9)
    let para = NSMutableParagraphStyle()
    para.paragraphSpacing = size * 0.5
    para.lineSpacing = 1.5
    var paragraphs: [String] = []
    for block in text.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\n\n") {
        var lines: [String] = []
        for raw in block.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("- ") || line.hasPrefix("* ") {
                lines.append("\u{2022} " + line.dropFirst(2))
            } else if lines.isEmpty {
                lines.append(line)
            } else {
                lines[lines.count - 1] += " " + line
            }
        }
        if !lines.isEmpty { paragraphs.append(lines.joined(separator: "\n")) }
    }
    let joined = paragraphs.joined(separator: "\n")
    var i = joined.startIndex
    var plain = ""
    func flush() {
        if !plain.isEmpty { out.append(oaAttr(plain, font, color)); plain = "" }
    }
    while i < joined.endIndex {
        let rest = joined[i...]
        if rest.hasPrefix("**"), let end = joined.range(of: "**", range: joined.index(i, offsetBy: 2)..<joined.endIndex) {
            flush()
            out.append(oaAttr(String(joined[joined.index(i, offsetBy: 2)..<end.lowerBound]), bold, color))
            i = end.upperBound
        } else if rest.hasPrefix("`"), let end = joined.range(of: "`", range: joined.index(after: i)..<joined.endIndex) {
            flush()
            out.append(oaAttr(String(joined[joined.index(after: i)..<end.lowerBound]), mono, t.text))
            i = end.upperBound
        } else {
            plain.append(joined[i])
            i = joined.index(after: i)
        }
    }
    flush()
    out.addAttribute(.paragraphStyle, value: para, range: NSRange(location: 0, length: out.length))
    return out
}

@MainActor
func oaSymbol(_ name: String, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor) -> NSImage? {
    let cfg = NSImage.SymbolConfiguration(pointSize: size, weight: weight).applying(.init(paletteColors: [color]))
    return NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
}

// MARK: - Base

/// A flipped view that lays itself out for a width and returns its height.
@MainActor
class OABox: NSView {
    override var isFlipped: Bool { true }
    func place(_ width: CGFloat) -> CGFloat { 0 }
    func naturalSize() -> CGSize { .zero }
    /// Vertical center of the first line, for aligning disclosure chevrons.
    var lineCenter: CGFloat { bounds.height / 2 }
}

/// Drawn text. `lines == 1` truncates; `0` wraps.
final class OAText: OABox {
    var text: NSAttributedString { didSet { cache = nil; needsDisplay = true } }
    let lines: Int
    private var cache: (CGFloat, CGFloat)?

    init(_ text: NSAttributedString, lines: Int = 0) {
        let m = NSMutableAttributedString(attributedString: text)
        if lines == 1 {
            let p = NSMutableParagraphStyle()
            p.lineBreakMode = .byTruncatingTail
            m.addAttribute(.paragraphStyle, value: p, range: NSRange(location: 0, length: m.length))
        }
        self.text = m
        self.lines = lines
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { fatalError() }

    private var singleLineHeight: CGFloat {
        let r = text.boundingRect(with: CGSize(width: 1e6, height: 1e6), options: [.usesLineFragmentOrigin, .usesFontLeading])
        return ceil(r.height)
    }

    override func naturalSize() -> CGSize {
        let r = text.boundingRect(with: CGSize(width: 1e6, height: 1e6), options: [.usesLineFragmentOrigin, .usesFontLeading])
        return CGSize(width: ceil(r.width) + 1, height: ceil(r.height))
    }

    override func place(_ width: CGFloat) -> CGFloat {
        if let c = cache, c.0 == width { return c.1 }
        let h: CGFloat
        if lines == 1 {
            h = singleLineHeight
        } else {
            h = ceil(text.boundingRect(with: CGSize(width: max(width, 1), height: 1e6), options: [.usesLineFragmentOrigin, .usesFontLeading]).height)
        }
        cache = (width, h)
        return h
    }

    override var lineCenter: CGFloat { min(bounds.height, singleLineHeight) / 2 }

    override func draw(_ dirtyRect: NSRect) {
        text.draw(with: bounds, options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine])
    }
}

/// Selectable wrapping text backed by NSTextView.
final class OATextView: OABox {
    let tv: NSTextView

    init(_ text: NSAttributedString) {
        let storage = NSTextStorage(attributedString: text)
        let lm = NSLayoutManager()
        let tc = NSTextContainer(size: CGSize(width: 100, height: 1e7))
        tc.lineFragmentPadding = 0
        tc.widthTracksTextView = false
        lm.addTextContainer(tc)
        storage.addLayoutManager(lm)
        tv = NSTextView(frame: .zero, textContainer: tc)
        tv.isEditable = false
        tv.isSelectable = true
        tv.drawsBackground = false
        tv.textContainerInset = .zero
        tv.isVerticallyResizable = false
        tv.isHorizontallyResizable = false
        super.init(frame: .zero)
        addSubview(tv)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func place(_ width: CGFloat) -> CGFloat {
        guard let tc = tv.textContainer, let lm = tv.layoutManager else { return 0 }
        tc.containerSize = CGSize(width: width, height: 1e7)
        lm.ensureLayout(for: tc)
        let h = ceil(lm.usedRect(for: tc).height)
        tv.frame = CGRect(x: 0, y: 0, width: width, height: h)
        return h
    }

    override var lineCenter: CGFloat {
        guard let lm = tv.layoutManager, lm.numberOfGlyphs > 0 else { return bounds.height / 2 }
        return lm.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil).height / 2
    }
}

/// Vertical stack. `gap` is the space before an item (ignored for the first visible one).
final class OAStack: OABox {
    private(set) var items: [(view: OABox, gap: CGFloat)] = []
    var insets: NSEdgeInsets
    var guideColor: NSColor?
    var guideX: CGFloat = 0

    init(insets: NSEdgeInsets = NSEdgeInsets()) {
        self.insets = insets
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { fatalError() }

    func add(_ v: OABox, gap: CGFloat = 8) {
        items.append((v, gap))
        addSubview(v)
    }

    var isEmpty: Bool { items.isEmpty }

    override func place(_ width: CGFloat) -> CGFloat {
        var y = insets.top
        var first = true
        let w = max(width - insets.left - insets.right, 10)
        for (v, gap) in items where !v.isHidden {
            if !first { y += gap }
            first = false
            let h = v.place(w)
            v.frame = CGRect(x: insets.left, y: y, width: w, height: h)
            y += h
        }
        return y + insets.bottom
    }

    override var lineCenter: CGFloat {
        guard let f = items.first(where: { !$0.view.isHidden })?.view else { return bounds.height / 2 }
        return f.frame.minY + f.lineCenter
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let c = guideColor else { return }
        c.setFill()
        NSRect(x: guideX, y: insets.top, width: 1, height: max(bounds.height - insets.top - insets.bottom, 0)).fill()
    }
}

/// Wrapping horizontal flow of chips.
final class OAFlow: OABox {
    private(set) var items: [OABox] = []
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

    func add(_ v: OABox) {
        items.append(v)
        addSubview(v)
    }

    override func place(_ width: CGFloat) -> CGFloat {
        var x: CGFloat = 0, y: CGFloat = 0, lineH: CGFloat = 0
        var line: [(OABox, CGFloat, CGFloat)] = []
        func finish() {
            for (v, vx, vh) in line { v.frame.origin = CGPoint(x: vx, y: y + (lineH - vh) / 2) }
            line = []
        }
        for v in items where !v.isHidden {
            let n = v.naturalSize()
            let w = min(n.width, width)
            let h = v.place(w)
            if x > 0, x + w > width {
                finish()
                y += lineH + lineSpacing
                x = 0
                lineH = 0
            }
            v.frame.size = CGSize(width: w, height: h)
            line.append((v, x, h))
            x += w + spacing
            lineH = max(lineH, h)
        }
        finish()
        return items.contains { !$0.isHidden } ? y + lineH : 0
    }

    override var lineCenter: CGFloat {
        guard let f = items.first(where: { !$0.isHidden }) else { return bounds.height / 2 }
        return f.frame.midY
    }
}

/// One line of items, vertically centered. Left items shrink in order when space runs out.
final class OALine: OABox {
    struct Item {
        let view: OABox
        let minWidth: CGFloat
    }
    private var left: [Item] = []
    private var right: [OABox] = []
    var spacing: CGFloat = 8
    var minHeight: CGFloat = 0

    func add(_ v: OABox, minWidth: CGFloat = 0) {
        left.append(Item(view: v, minWidth: minWidth))
        addSubview(v)
    }

    func addRight(_ v: OABox) {
        right.append(v)
        addSubview(v)
    }

    override func place(_ width: CGFloat) -> CGFloat {
        let rightSizes = right.map { $0.naturalSize() }
        let rightW = rightSizes.reduce(0) { $0 + $1.width } + CGFloat(right.count) * spacing
        var avail = width - rightW
        var frames: [(OABox, CGFloat, CGFloat)] = []
        var x: CGFloat = 0
        var h = minHeight
        for item in left {
            let n = item.view.naturalSize()
            let w = min(n.width, max(avail, 0))
            if w < max(min(item.minWidth, n.width), 1) {
                item.view.isHidden = true
                continue
            }
            item.view.isHidden = false
            let ih = item.view.place(w)
            frames.append((item.view, x, w))
            item.view.frame.size = CGSize(width: w, height: ih)
            h = max(h, ih)
            x += w + spacing
            avail -= w + spacing
        }
        var rx = width
        for (v, n) in zip(right, rightSizes).reversed() {
            rx -= n.width
            _ = v.place(n.width)
            v.frame = CGRect(x: rx, y: 0, width: n.width, height: n.height)
            h = max(h, n.height)
            rx -= spacing
        }
        for (v, vx, _) in frames { v.frame.origin = CGPoint(x: vx, y: (h - v.frame.height) / 2) }
        for v in right { v.frame.origin.y = (h - v.frame.height) / 2 }
        return h
    }

    override func naturalSize() -> CGSize {
        let all = left.map(\.view) + right
        let sizes = all.map { $0.naturalSize() }
        return CGSize(width: sizes.reduce(0) { $0 + $1.width } + CGFloat(max(all.count - 1, 0)) * spacing,
                      height: max(sizes.map(\.height).max() ?? 0, minHeight))
    }
}

/// Fixed-size icon.
final class OAIcon: OABox {
    let image: NSImage?
    let side: CGFloat

    init(_ image: NSImage?, side: CGFloat) {
        self.image = image
        self.side = side
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func naturalSize() -> CGSize { CGSize(width: side, height: side) }
    override func place(_ width: CGFloat) -> CGFloat { side }
    override func draw(_ dirtyRect: NSRect) {
        guard let img = image else { return }
        let s = img.size
        let scale = min(side / max(s.width, 1), side / max(s.height, 1), 1)
        let r = CGRect(x: (side - s.width * scale) / 2, y: (side - s.height * scale) / 2, width: s.width * scale, height: s.height * scale)
        img.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
}

/// A rounded label: method pills, status codes, constraints, badges.
final class OAChip: OABox {
    let text: NSAttributedString
    let fill: NSColor?
    let stroke: NSColor?
    let icon: NSImage?
    var minWidth: CGFloat = 0
    var padH: CGFloat = 6
    var padV: CGFloat = 2
    var radius: CGFloat = 5

    init(_ text: NSAttributedString, fill: NSColor?, stroke: NSColor? = nil, icon: NSImage? = nil) {
        self.text = text
        self.fill = fill
        self.stroke = stroke
        self.icon = icon
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { fatalError() }

    private var textSize: CGSize {
        let r = text.boundingRect(with: CGSize(width: 1e6, height: 1e6), options: [.usesLineFragmentOrigin, .usesFontLeading])
        return CGSize(width: ceil(r.width), height: ceil(r.height))
    }

    private var iconWidth: CGFloat { icon.map { $0.size.width + 4 } ?? 0 }

    override func naturalSize() -> CGSize {
        let s = textSize
        return CGSize(width: max(s.width + iconWidth + padH * 2, minWidth), height: s.height + padV * 2)
    }

    override func place(_ width: CGFloat) -> CGFloat { naturalSize().height }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.25, dy: 0.25), xRadius: radius, yRadius: radius)
        if let fill { fill.setFill(); path.fill() }
        if let stroke { stroke.setStroke(); path.lineWidth = 0.5; path.stroke() }
        let s = textSize
        let contentW = s.width + iconWidth
        var x = max((bounds.width - contentW) / 2, padH)
        if let icon {
            let r = CGRect(x: x, y: (bounds.height - icon.size.height) / 2, width: icon.size.width, height: icon.size.height)
            icon.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            x += iconWidth
        }
        text.draw(with: CGRect(x: x, y: (bounds.height - s.height) / 2, width: bounds.width - x - padH + 1, height: s.height),
                  options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine])
    }
}

/// A borderless button with an SF Symbol, hover highlight and press feedback.
final class OAButton: OABox {
    private let t: ResolvedTheme
    private var title: String
    private var symbol: String
    private let action: (OAButton) -> Void
    private var hover = false { didSet { needsDisplay = true } }
    private var pressed = false { didSet { needsDisplay = true } }
    private var flashToken = 0

    init(_ title: String, symbol: String, t: ResolvedTheme, action: @escaping (OAButton) -> Void) {
        self.t = t
        self.title = title
        self.symbol = symbol
        self.action = action
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(title)
    }
    required init?(coder: NSCoder) { fatalError() }

    private var label: NSAttributedString { oaAttr(title, t.font(11.5, .medium), hover ? t.text : t.secondaryText) }
    private var image: NSImage? { oaSymbol(symbol, size: 10.5 * t.scale, weight: .medium, color: hover ? t.text : t.secondaryText) }

    override func naturalSize() -> CGSize {
        let r = label.boundingRect(with: CGSize(width: 1e6, height: 1e6), options: [.usesLineFragmentOrigin, .usesFontLeading])
        let iw = image.map { $0.size.width + 5 } ?? 0
        return CGSize(width: ceil(r.width) + iw + 16, height: max(ceil(r.height) + 8, 22))
    }

    override func place(_ width: CGFloat) -> CGFloat { naturalSize().height }

    /// Shows `text` with a checkmark for a moment, then restores the button.
    func flash(_ text: String) {
        let old = (title, symbol)
        title = text
        symbol = "checkmark"
        flashToken += 1
        let token = flashToken
        needsDisplay = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_400_000_000)
            guard let self, self.flashToken == token else { return }
            self.title = old.0
            self.symbol = old.1
            self.needsDisplay = true
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { hover = true }
    override func mouseExited(with event: NSEvent) { hover = false; pressed = false }
    override func mouseDown(with event: NSEvent) { pressed = true }
    override func mouseUp(with event: NSEvent) {
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        pressed = false
        if inside { action(self) }
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func accessibilityPerformPress() -> Bool { action(self); return true }

    override func draw(_ dirtyRect: NSRect) {
        if hover || pressed {
            (pressed ? t.text.withAlphaComponent(0.14) : t.text.withAlphaComponent(0.07)).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
        }
        let l = label
        let r = l.boundingRect(with: CGSize(width: 1e6, height: 1e6), options: [.usesLineFragmentOrigin, .usesFontLeading])
        var x: CGFloat = 8
        if let img = image {
            img.draw(in: CGRect(x: x, y: (bounds.height - img.size.height) / 2, width: img.size.width, height: img.size.height),
                     from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            x += img.size.width + 5
        }
        l.draw(with: CGRect(x: x, y: (bounds.height - ceil(r.height)) / 2, width: ceil(r.width) + 1, height: ceil(r.height)),
               options: [.usesLineFragmentOrigin, .usesFontLeading])
    }
}

/// Rounded container that stacks rows with hairline separators, like a grouped list.
final class OAGroup: OABox {
    private(set) var rows: [OABox] = []
    var fill: NSColor?
    var stroke: NSColor?
    var separator: NSColor
    var separatorInset: CGFloat = 0
    var radius: CGFloat = 10
    private var separatorYs: [CGFloat] = []

    init(fill: NSColor?, stroke: NSColor?, separator: NSColor) {
        self.fill = fill
        self.stroke = stroke
        self.separator = separator
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { fatalError() }

    func add(_ v: OABox) {
        rows.append(v)
        addSubview(v)
    }

    override func place(_ width: CGFloat) -> CGFloat {
        var y: CGFloat = 0
        separatorYs = []
        for (i, v) in rows.enumerated() where !v.isHidden {
            if i > 0 { separatorYs.append(y) }
            let h = v.place(width)
            v.frame = CGRect(x: 0, y: y, width: width, height: h)
            y += h
        }
        needsDisplay = true
        return y
    }

    override var lineCenter: CGFloat { rows.first.map { $0.frame.minY + $0.lineCenter } ?? 0 }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
        if let fill { fill.setFill(); path.fill() }
        separator.setFill()
        for y in separatorYs {
            NSRect(x: separatorInset, y: y - 0.25, width: bounds.width - separatorInset, height: 0.5).fill()
        }
        if let stroke { stroke.setStroke(); path.lineWidth = 0.5; path.stroke() }
    }
}

/// A row with a clickable header and lazily built content.
final class OADisclosure: OABox {
    let key: String
    let header: OABox
    private let makeContent: () -> OABox
    private(set) var content: OABox?
    private(set) var isOpen = false
    private let t: ResolvedTheme
    var onToggle: (OADisclosure) -> Void = { _ in }
    var padH: CGFloat = 12
    var padV: CGFloat = 9
    var chevronSpace: CGFloat = 20
    var contentInset: CGFloat = 0
    var openSeparator: NSColor?
    var hoverInset: CGFloat = 4
    private var headerHeight: CGFloat = 0
    private var hover = false { didSet { if hover != oldValue { needsDisplay = true } } }
    private var pressedInHeader = false

    init(key: String, header: OABox, t: ResolvedTheme, open: Bool, content: @escaping () -> OABox) {
        self.key = key
        self.header = header
        self.t = t
        self.makeContent = content
        super.init(frame: .zero)
        addSubview(header)
        setAccessibilityElement(true)
        setAccessibilityRole(.disclosureTriangle)
        if open { setOpen(true) }
    }
    required init?(coder: NSCoder) { fatalError() }

    func setOpen(_ open: Bool) {
        isOpen = open
        if open, content == nil {
            let c = makeContent()
            content = c
            addSubview(c)
        }
        content?.isHidden = !open
        setAccessibilityExpanded(open)
        needsDisplay = true
    }

    func toggle() {
        setOpen(!isOpen)
        onToggle(self)
    }

    override func place(_ width: CGFloat) -> CGFloat {
        let hx = padH + chevronSpace
        let hh = header.place(max(width - hx - padH, 20))
        header.frame = CGRect(x: hx, y: padV, width: max(width - hx - padH, 20), height: hh)
        headerHeight = hh + padV * 2
        var h = headerHeight
        if isOpen, let c = content {
            let ch = c.place(width - contentInset)
            c.frame = CGRect(x: contentInset, y: headerHeight, width: width - contentInset, height: ch)
            h += ch
        }
        if !trackingAreas.isEmpty || window != nil { updateTrackingAreas() }
        return h
    }

    override var lineCenter: CGFloat { padV + header.lineCenter }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: CGRect(x: 0, y: 0, width: bounds.width, height: headerHeight),
                                       options: [.mouseEnteredAndExited, .activeInActiveApp], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { hover = true }
    override func mouseExited(with event: NSEvent) { hover = false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        pressedInHeader = convert(event.locationInWindow, from: nil).y < headerHeight
    }

    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if pressedInHeader, p.y < headerHeight, p.y >= 0 { toggle() }
        pressedInHeader = false
    }

    override func accessibilityPerformPress() -> Bool { toggle(); return true }

    override func draw(_ dirtyRect: NSRect) {
        if hover {
            t.text.withAlphaComponent(t.dark ? 0.06 : 0.045).setFill()
            NSBezierPath(roundedRect: CGRect(x: hoverInset, y: 3, width: bounds.width - hoverInset * 2, height: headerHeight - 6),
                         xRadius: 6, yRadius: 6).fill()
        }
        if isOpen, content != nil, let sep = openSeparator {
            sep.setFill()
            NSRect(x: padH + chevronSpace, y: headerHeight - 0.25, width: bounds.width - padH * 2 - chevronSpace, height: 0.5).fill()
        }
        let cx = padH + 6
        let cy = lineCenter
        let s: CGFloat = 3.4 * t.scale
        let path = NSBezierPath()
        if isOpen {
            path.move(to: CGPoint(x: cx - s, y: cy - s / 2))
            path.line(to: CGPoint(x: cx, y: cy + s / 2))
            path.line(to: CGPoint(x: cx + s, y: cy - s / 2))
        } else {
            path.move(to: CGPoint(x: cx - s / 2, y: cy - s))
            path.line(to: CGPoint(x: cx + s / 2, y: cy))
            path.line(to: CGPoint(x: cx - s / 2, y: cy + s))
        }
        path.lineWidth = 1.6
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        (hover ? t.secondaryText : t.tertiaryText).setStroke()
        path.stroke()
    }
}

/// Header-less padded row (a leaf in a list).
final class OAPad: OABox {
    let inner: OABox
    let insets: NSEdgeInsets

    init(_ inner: OABox, _ insets: NSEdgeInsets) {
        self.inner = inner
        self.insets = insets
        super.init(frame: .zero)
        addSubview(inner)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func place(_ width: CGFloat) -> CGFloat {
        let w = max(width - insets.left - insets.right, 10)
        let h = inner.place(w)
        inner.frame = CGRect(x: insets.left, y: insets.top, width: w, height: h)
        return h + insets.top + insets.bottom
    }

    override func naturalSize() -> CGSize {
        let n = inner.naturalSize()
        return CGSize(width: n.width + insets.left + insets.right, height: n.height + insets.top + insets.bottom)
    }

    override var lineCenter: CGFloat { insets.top + inner.lineCenter }
}

/// Two columns side by side; stacks them when narrow.
final class OAColumns: OABox {
    let leftView: OABox
    let rightView: OABox
    var leftWidth: (CGFloat) -> CGFloat = { min(220, $0 * 0.32) }
    var gap: CGFloat = 16

    init(_ l: OABox, _ r: OABox) {
        leftView = l
        rightView = r
        super.init(frame: .zero)
        addSubview(l)
        addSubview(r)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func place(_ width: CGFloat) -> CGFloat {
        if width < 420 {
            let lh = leftView.place(width)
            leftView.frame = CGRect(x: 0, y: 0, width: width, height: lh)
            let rh = rightView.place(width)
            rightView.frame = CGRect(x: 0, y: lh + 6, width: width, height: rh)
            return lh + 6 + rh
        }
        let lw = leftWidth(width)
        let lh = leftView.place(lw)
        leftView.frame = CGRect(x: 0, y: 0, width: lw, height: lh)
        let rw = width - lw - gap
        let rh = rightView.place(rw)
        rightView.frame = CGRect(x: lw + gap, y: 0, width: rw, height: rh)
        return max(lh, rh)
    }
}

/// A hairline rule.
final class OARule: OABox {
    let color: NSColor
    init(_ color: NSColor) {
        self.color = color
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func place(_ width: CGFloat) -> CGFloat { 1 }
    override func draw(_ dirtyRect: NSRect) {
        color.setFill()
        NSRect(x: 0, y: 0.25, width: bounds.width, height: 0.5).fill()
    }
}

/// Code with a title bar and a copy button.
final class OACode: OABox {
    private let titleLine = OALine()
    private let body: OATextView
    private let fill: NSColor
    private let stroke: NSColor
    private let separator: NSColor
    private var barHeight: CGFloat = 0

    init(title: String, code: String, language: String?, t: ResolvedTheme, fill: NSColor) {
        self.fill = fill
        self.stroke = t.border
        self.separator = t.border
        body = OATextView(Highlighter.highlight(code, language: language, theme: t, fontSize: 12 * t.scale))
        super.init(frame: .zero)
        titleLine.add(OAText(oaAttr(title, t.font(11, .semibold), t.secondaryText), lines: 1), minWidth: 20)
        titleLine.addRight(OAButton("Copy", symbol: "doc.on.doc", t: t) { b in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(code, forType: .string)
            b.flash("Copied")
        })
        addSubview(titleLine)
        addSubview(body)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func place(_ width: CGFloat) -> CGFloat {
        let lh = titleLine.place(width - 12 - 4)
        titleLine.frame = CGRect(x: 12, y: 3, width: width - 16, height: lh)
        barHeight = lh + 6
        let bh = body.place(width - 28)
        body.frame = CGRect(x: 14, y: barHeight + 10, width: width - 28, height: bh)
        return barHeight + 10 + bh + 12
    }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
        fill.setFill()
        path.fill()
        separator.setFill()
        NSRect(x: 0, y: barHeight - 0.25, width: bounds.width, height: 0.5).fill()
        stroke.setStroke()
        path.lineWidth = 0.5
        path.stroke()
    }
}
