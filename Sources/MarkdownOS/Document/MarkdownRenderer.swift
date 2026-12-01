import AppKit
import Markdown
import SwiftMath
import Yams

extension NSAttributedString.Key {
    /// "start:end" source lines (0-based, end exclusive, relative to the body) of the block a run belongs to.
    static let mdBlockLines = NSAttributedString.Key("mdBlockLines")
    static let mdInlineCode = NSAttributedString.Key("mdInlineCode")
    /// "id:depth" of the blockquote a run belongs to; the id keeps adjacent quotes apart.
    static let mdQuote = NSAttributedString.Key("mdQuote")
    /// Alert kind: note, tip, important, warning, caution.
    static let mdAlert = NSAttributedString.Key("mdAlert")
    /// Heading id on the heading's text.
    static let mdHeading = NSAttributedString.Key("mdHeading")
    /// Horizontal rule paragraph.
    static let mdRule = NSAttributedString.Key("mdRule")
}

struct HeadingInfo {
    let id: String
    let level: Int
    let text: String
}

/// One piece of a rendered document. Rich text runs are merged so selection flows
/// across paragraphs, headings and lists; everything else is its own view.
enum DocBlock {
    case rich(NSAttributedString, indent: CGFloat)
    case code(language: String, code: String, lines: Range<Int>, indent: CGFloat)
    case diagram(language: String, source: String, lines: Range<Int>, indent: CGFloat)
    case openapi(info: String, source: String, lines: Range<Int>, indent: CGFloat)
    case math(String, lines: Range<Int>, indent: CGFloat)
    case table(TableContent, lines: Range<Int>, indent: CGFloat)
    case frontMatter([(String, String)], raw: String)
}

struct TableContent {
    var header: [NSAttributedString]
    var rows: [[NSAttributedString]]
    var alignments: [NSTextAlignment]
}

struct RenderedDocument {
    var blocks: [DocBlock]
    var headings: [HeadingInfo]
    /// Source lines of the body (front matter removed), for block copy.
    var bodyLines: [String]
}

@MainActor
struct MarkdownRenderer {
    let theme: ResolvedTheme
    let baseURL: URL?

    // MARK: Entry

    func render(_ text: String) -> RenderedDocument {
        let (front, raw, original) = Self.splitFrontMatter(text)
        let body = Self.footnotes(original)
        let doc = Document(parsing: body)
        var builder = Builder(renderer: self, bodyLines: body.components(separatedBy: "\n"))
        if let front { builder.blocks.append(.frontMatter(front, raw: raw)) }
        for child in doc.children { builder.block(child, ctx: .root) }
        builder.flushRich()
        return RenderedDocument(blocks: builder.blocks, headings: builder.headings, bodyLines: builder.bodyLines)
    }

    static func splitFrontMatter(_ text: String) -> ([(String, String)]?, String, String) {
        guard text.hasPrefix("---\n") || text.hasPrefix("---\r\n") else { return (nil, "", text) }
        let lines = text.components(separatedBy: "\n")
        guard let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" || $0.trimmingCharacters(in: .whitespaces) == "..." }) else {
            return (nil, "", text)
        }
        let yaml = lines[1..<end].joined(separator: "\n")
        let raw = lines[0...end].joined(separator: "\n")
        let body = lines[(end + 1)...].joined(separator: "\n")
        guard let parsed = try? Yams.load(yaml: yaml) as? [String: Any] else { return (nil, "", text) }
        // Keep the file's key order.
        var keys: [String] = []
        for line in lines[1..<end] {
            if let colon = line.firstIndex(of: ":"), !line.hasPrefix(" "), !line.hasPrefix("-") {
                keys.append(String(line[..<colon]).trimmingCharacters(in: .whitespaces))
            }
        }
        for k in parsed.keys.sorted() where !keys.contains(k) { keys.append(k) }
        let pairs = keys.compactMap { k -> (String, String)? in
            guard let v = parsed[k] else { return nil }
            return (k, describe(v))
        }
        return (pairs, raw, body)
    }

    /// GitHub-style footnotes, which swift-markdown does not parse: references become
    /// superscript numbers and definitions move to a numbered list at the end. Definition
    /// lines are blanked rather than removed so source line numbers stay stable.
    static func footnotes(_ body: String) -> String {
        guard body.contains("[^") else { return body }
        var lines = body.components(separatedBy: "\n")
        var order: [String] = []
        var defs: [String: String] = [:]
        let defRE = try! NSRegularExpression(pattern: #"^\[\^([^\]]+)\]:\s*(.*)$"#)
        for (i, line) in lines.enumerated() {
            let ns = line as NSString
            if let m = defRE.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) {
                defs[ns.substring(with: m.range(at: 1))] = ns.substring(with: m.range(at: 2))
                lines[i] = ""
            }
        }
        guard !defs.isEmpty else { return body }
        let supers: [Character] = ["⁰", "¹", "²", "³", "⁴", "⁵", "⁶", "⁷", "⁸", "⁹"]
        func sup(_ n: Int) -> String { String(String(n).compactMap { $0.wholeNumberValue.map { supers[$0] } }) }
        let refRE = try! NSRegularExpression(pattern: #"\[\^([^\]]+)\]"#)
        for (i, line) in lines.enumerated() where line.contains("[^") {
            let ns = line as NSString
            var out = line
            let matches = refRE.matches(in: line, range: NSRange(location: 0, length: ns.length))
                .filter { defs[ns.substring(with: $0.range(at: 1))] != nil }
            // Number in reading order first, then replace back to front so ranges stay valid.
            for m in matches {
                let id = ns.substring(with: m.range(at: 1))
                if !order.contains(id) { order.append(id) }
            }
            for m in matches.reversed() {
                let n = order.firstIndex(of: ns.substring(with: m.range(at: 1)))! + 1
                out = (out as NSString).replacingCharacters(in: m.range, with: sup(n))
            }
            lines[i] = out
        }
        var notes = "\n\n---\n\n"
        for (i, id) in order.enumerated() { notes += "\(i + 1). \(defs[id] ?? "")\n" }
        return lines.joined(separator: "\n") + notes
    }

    static func describe(_ v: Any) -> String {
        switch v {
        case let a as [Any]: return a.map { describe($0) }.joined(separator: ", ")
        case let d as Date:
            let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.timeZone = TimeZone(identifier: "UTC")
            return f.string(from: d)
        case let m as [String: Any]: return m.map { "\($0.key): \(describe($0.value))" }.sorted().joined(separator: ", ")
        default: return "\(v)"
        }
    }

    static func slug(_ text: String) -> String {
        let lowered = text.lowercased()
        var out = ""
        for scalar in lowered.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) || scalar == "-" || scalar == "_" { out.unicodeScalars.append(scalar) }
            else if CharacterSet.whitespaces.contains(scalar) { out.append("-") }
        }
        return out.isEmpty ? "section" : out
    }

    // MARK: Builder

    struct Ctx {
        var listDepth = 0
        var quoteDepth = 0
        var alert: String?
        var quoteID = 0
        var indent: CGFloat = 0
        static let root = Ctx()
    }

    @MainActor
    struct Builder {
        let renderer: MarkdownRenderer
        let bodyLines: [String]
        var blocks: [DocBlock] = []
        var headings: [HeadingInfo] = []
        var rich = NSMutableAttributedString()
        private var quoteSerial = 0
        private var usedSlugs: [String: Int] = [:]

        init(renderer: MarkdownRenderer, bodyLines: [String]) {
            self.renderer = renderer
            self.bodyLines = bodyLines
        }

        var theme: ResolvedTheme { renderer.theme }

        mutating func flushRich() {
            guard rich.length > 0 else { return }
            // Drop the trailing newline so the view has no empty last line.
            if rich.string.hasSuffix("\n") { rich.deleteCharacters(in: NSRange(location: rich.length - 1, length: 1)) }
            blocks.append(.rich(rich, indent: 0))
            rich = NSMutableAttributedString()
        }

        func lines(_ m: Markup) -> Range<Int> {
            guard let r = m.range else { return 0..<0 }
            return (r.lowerBound.line - 1)..<(r.upperBound.line)
        }

        // MARK: Blocks

        mutating func block(_ m: Markup, ctx: Ctx) {
            switch m {
            case let h as Heading:
                heading(h, ctx: ctx)
            case let p as Paragraph:
                if let math = displayMath(p) {
                    flushRich()
                    blocks.append(.math(math, lines: lines(p), indent: ctx.indent))
                } else {
                    paragraph(inlines(p.children, ctx: ctx), m: p, ctx: ctx)
                }
            case let code as CodeBlock:
                codeBlock(code, ctx: ctx)
            case let q as BlockQuote:
                blockQuote(q, ctx: ctx)
            case let list as UnorderedList:
                listItems(Array(list.listItems), ordered: false, start: 1, ctx: ctx)
            case let list as OrderedList:
                listItems(Array(list.listItems), ordered: true, start: Int(list.startIndex), ctx: ctx)
            case let t as Markdown.Table:
                flushRich()
                blocks.append(.table(table(t), lines: lines(t), indent: ctx.indent))
            case is ThematicBreak:
                let s = NSMutableAttributedString(string: "\u{00A0}\n", attributes: [
                    .font: NSFont.systemFont(ofSize: 6), .paragraphStyle: paragraphStyle(ctx, spacingBefore: 10, spacingAfter: 18),
                    .mdRule: true, .mdBlockLines: lineAttr(lines(m)),
                ])
                rich.append(s)
            case let html as HTMLBlock:
                let text = Self.stripHTML(html.rawHTML)
                if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let s = NSAttributedString(string: text.trimmingCharacters(in: .whitespacesAndNewlines),
                                               attributes: baseAttrs(ctx, color: theme.secondaryText))
                    paragraph(s, m: m, ctx: ctx)
                }
            default:
                for child in m.children { block(child, ctx: ctx) }
            }
        }

        mutating func heading(_ h: Heading, ctx: Ctx) {
            let level = h.level
            let text = h.plainText
            var id = MarkdownRenderer.slug(text)
            let n = usedSlugs[id, default: 0]
            usedSlugs[id] = n + 1
            if n > 0 { id += "-\(n)" }
            headings.append(HeadingInfo(id: id, level: level, text: text))

            let sizes: [CGFloat] = [28, 22, 18, 16, 15, 14]
            let weights: [NSFont.Weight] = [.bold, .bold, .semibold, .semibold, .semibold, .semibold]
            let size = sizes[min(level, 6) - 1]
            let font = theme.font(size, weights[min(level, 6) - 1])
            let s = NSMutableAttributedString(attributedString: inlines(h.children, ctx: ctx, font: font))
            let p = paragraphStyle(ctx, spacingBefore: [26, 26, 20, 16, 14, 14][min(level, 6) - 1] * theme.scale,
                                   spacingAfter: [10, 8, 6, 4, 4, 4][min(level, 6) - 1] * theme.scale)
            p.lineSpacing = 2
            let full = NSRange(location: 0, length: s.length)
            s.addAttribute(.paragraphStyle, value: p, range: full)
            s.addAttribute(.mdHeading, value: id, range: full)
            s.addAttribute(.kern, value: level <= 2 ? -0.3 : -0.1, range: full)
            if level == 6 { s.addAttribute(.foregroundColor, value: theme.secondaryText, range: full) }
            s.append(NSAttributedString(string: "\n", attributes: [.paragraphStyle: p, .font: font]))
            s.addAttribute(.mdBlockLines, value: lineAttr(lines(h)), range: NSRange(location: 0, length: s.length))
            rich.append(s)
        }

        mutating func paragraph(_ content: NSAttributedString, m: Markup, ctx: Ctx, marker: NSAttributedString? = nil, spacingAfter: CGFloat? = nil) {
            let s = NSMutableAttributedString()
            if let marker { s.append(marker) }
            s.append(content)
            s.append(NSAttributedString(string: "\n", attributes: baseAttrs(ctx)))
            let p = paragraphStyle(ctx, spacingBefore: 0, spacingAfter: spacingAfter ?? theme.bodySize * 0.75)
            s.addAttribute(.paragraphStyle, value: p, range: NSRange(location: 0, length: s.length))
            decorate(s, ctx: ctx)
            s.addAttribute(.mdBlockLines, value: lineAttr(lines(m)), range: NSRange(location: 0, length: s.length))
            rich.append(s)
        }

        mutating func codeBlock(_ code: CodeBlock, ctx: Ctx) {
            let info = (code.language ?? "").trimmingCharacters(in: .whitespaces)
            let lang = info.split(separator: " ").first.map { String($0).lowercased() } ?? ""
            let rest = info.split(separator: " ", maxSplits: 1).dropFirst().first.map(String.init) ?? ""
            let source = code.code.hasSuffix("\n") ? String(code.code.dropLast()) : code.code
            flushRich()
            switch lang {
            case "mermaid", "c4", "c4plantuml":
                blocks.append(.diagram(language: lang, source: source, lines: lines(code), indent: ctx.indent))
            case "plantuml" where source.contains("C4") || source.contains("Person(") || source.contains("System("):
                blocks.append(.diagram(language: lang, source: source, lines: lines(code), indent: ctx.indent))
            case "openapi", "swagger":
                blocks.append(.openapi(info: rest, source: source, lines: lines(code), indent: ctx.indent))
            case "math", "latex", "tex", "katex":
                blocks.append(.math(source, lines: lines(code), indent: ctx.indent))
            default:
                blocks.append(.code(language: lang, code: source, lines: lines(code), indent: ctx.indent))
            }
        }

        mutating func blockQuote(_ q: BlockQuote, ctx: Ctx) {
            var inner = ctx
            inner.quoteDepth += 1
            quoteSerial += 1
            inner.quoteID = quoteSerial
            let children = Array(q.children)
            // GitHub alert: first paragraph starts with [!KIND]
            if let first = children.first as? Paragraph {
                let raw = first.plainText.trimmingCharacters(in: .whitespaces)
                let kinds = ["NOTE", "TIP", "IMPORTANT", "WARNING", "CAUTION"]
                if let kind = kinds.first(where: { raw.uppercased().hasPrefix("[!\($0)]") }) {
                    inner.alert = kind.lowercased()
                    alertTitle(kind, ctx: inner, m: q)
                    // Rest of the first paragraph after the marker.
                    let content = NSMutableAttributedString(attributedString: inlines(first.children, ctx: inner))
                    let marker = "[!\(kind)]"
                    if let r = content.string.range(of: marker, options: .caseInsensitive) {
                        let ns = NSRange(r, in: content.string)
                        content.deleteCharacters(in: NSRange(location: 0, length: ns.upperBound))
                    }
                    while content.length > 0, let c = content.string.first, c == "\n" || c == " " || c == "\u{2028}" {
                        content.deleteCharacters(in: NSRange(location: 0, length: 1))
                    }
                    if content.length > 0 { paragraph(content, m: first, ctx: inner, spacingAfter: children.count > 1 ? nil : 2) }
                    for child in children.dropFirst() { block(child, ctx: inner) }
                    endQuote(ctx: inner)
                    return
                }
            }
            for child in children { block(child, ctx: inner) }
            endQuote(ctx: inner)
        }

        mutating func alertTitle(_ kind: String, ctx: Ctx, m: Markup) {
            let color = alertColor(kind.lowercased())
            let symbol = ["NOTE": "info.circle", "TIP": "lightbulb", "IMPORTANT": "exclamationmark.bubble",
                          "WARNING": "exclamationmark.triangle", "CAUTION": "exclamationmark.octagon"][kind] ?? "info.circle"
            let s = NSMutableAttributedString()
            s.append(symbolAttachment(symbol, color: color, size: theme.bodySize * 0.95))
            s.append(NSAttributedString(string: "  " + kind.capitalized, attributes: [
                .font: theme.font(14, .semibold), .foregroundColor: color,
            ]))
            s.append(NSAttributedString(string: "\n", attributes: baseAttrs(ctx)))
            let p = paragraphStyle(ctx, spacingBefore: 4, spacingAfter: 4)
            s.addAttribute(.paragraphStyle, value: p, range: NSRange(location: 0, length: s.length))
            decorate(s, ctx: ctx)
            s.addAttribute(.mdBlockLines, value: lineAttr(lines(m)), range: NSRange(location: 0, length: s.length))
            rich.append(s)
        }

        /// Adds a little space after a quote so the next paragraph does not touch the bar.
        mutating func endQuote(ctx: Ctx) {
            guard rich.length > 0 else { return }
            let last = NSRange(location: rich.length - 1, length: 1)
            if let p = rich.attribute(.paragraphStyle, at: last.location, effectiveRange: nil) as? NSParagraphStyle {
                let m = p.mutableCopy() as! NSMutableParagraphStyle
                m.paragraphSpacing = max(m.paragraphSpacing, theme.bodySize * 0.9 + (ctx.alert != nil ? 10 : 4))
                let para = (rich.string as NSString).paragraphRange(for: last)
                rich.addAttribute(.paragraphStyle, value: m, range: para)
            }
        }

        mutating func listItems(_ items: [ListItem], ordered: Bool, start: Int, ctx: Ctx) {
            var inner = ctx
            inner.listDepth += 1
            for (i, item) in items.enumerated() {
                let marker: NSAttributedString
                if let box = item.checkbox {
                    let checked = box == .checked
                    let m = NSMutableAttributedString()
                    m.append(symbolAttachment(checked ? "checkmark.square.fill" : "square",
                                              colors: checked ? [theme.background, theme.accent] : [theme.tertiaryText], size: theme.bodySize))
                    m.append(NSAttributedString(string: "\t", attributes: baseAttrs(inner)))
                    marker = m
                } else if ordered {
                    marker = NSAttributedString(string: "\(start + i).\t", attributes: baseAttrs(inner, color: theme.secondaryText,
                                                                                               font: .monospacedDigitSystemFont(ofSize: theme.bodySize, weight: .regular)))
                } else {
                    let bullets = ["•", "◦", "▪︎"]
                    marker = NSAttributedString(string: "\(bullets[(inner.listDepth - 1) % 3])\t", attributes: baseAttrs(inner, color: theme.secondaryText))
                }
                var first = true
                for child in item.children {
                    if let p = child as? Paragraph, first {
                        let content = NSMutableAttributedString(attributedString: inlines(p.children, ctx: inner))
                        if item.checkbox == .checked {
                            content.addAttribute(.foregroundColor, value: theme.secondaryText, range: NSRange(location: 0, length: content.length))
                        }
                        paragraph(content, m: item, ctx: inner, marker: marker, spacingAfter: theme.bodySize * 0.3)
                        first = false
                    } else {
                        if first {
                            paragraph(NSAttributedString(string: ""), m: item, ctx: inner, marker: marker, spacingAfter: theme.bodySize * 0.3)
                            first = false
                        }
                        var nested = inner
                        nested.indent = CGFloat(inner.listDepth) * 26 * theme.scale
                        block(child, ctx: nested)
                    }
                }
            }
            if ctx.listDepth == 0, rich.length > 0 {
                let last = NSRange(location: rich.length - 1, length: 1)
                if let p = rich.attribute(.paragraphStyle, at: last.location, effectiveRange: nil) as? NSParagraphStyle {
                    let m = p.mutableCopy() as! NSMutableParagraphStyle
                    m.paragraphSpacing = theme.bodySize * 0.75
                    rich.addAttribute(.paragraphStyle, value: m, range: (rich.string as NSString).paragraphRange(for: last))
                }
            }
        }

        func table(_ t: Markdown.Table) -> TableContent {
            let aligns: [NSTextAlignment] = t.columnAlignments.map {
                switch $0 { case .center: return .center; case .right: return .right; default: return .left }
            }
            let ctx = Ctx.root
            let header: [NSAttributedString] = Array(t.head.cells).map { cell in inlines(cell.children, ctx: ctx, font: theme.font(13.5, .semibold)) }
            let rows: [[NSAttributedString]] = Array(t.body.rows).map { row in Array(row.cells).map { cell in inlines(cell.children, ctx: ctx, font: theme.font(13.5)) } }
            let count = max(header.count, rows.map(\.count).max() ?? 0)
            return TableContent(
                header: header + Array(repeating: NSAttributedString(), count: count - header.count),
                rows: rows.map { $0 + Array(repeating: NSAttributedString(), count: max(0, count - $0.count)) },
                alignments: aligns + Array(repeating: .left, count: max(0, count - aligns.count)))
        }

        func displayMath(_ p: Paragraph) -> String? {
            let src = lines(p).compactMap { $0 < bodyLines.count ? bodyLines[$0] : nil }.joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard src.hasPrefix("$$"), src.hasSuffix("$$"), src.count > 4 else { return nil }
            return String(src.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        // MARK: Styles

        func paragraphStyle(_ ctx: Ctx, spacingBefore: CGFloat, spacingAfter: CGFloat) -> NSMutableParagraphStyle {
            let p = NSMutableParagraphStyle()
            let quoteIndent = CGFloat(ctx.quoteDepth) * 18 + (ctx.alert != nil ? 12 : 0)
            let listIndent = CGFloat(ctx.listDepth) * 26 * theme.scale
            let base = ctx.indent + quoteIndent
            p.firstLineHeadIndent = ctx.listDepth > 0 ? base + listIndent - 20 * theme.scale : base
            p.headIndent = base + listIndent
            p.tabStops = [NSTextTab(textAlignment: .left, location: base + listIndent)]
            p.defaultTabInterval = 26
            p.paragraphSpacing = spacingAfter
            p.paragraphSpacingBefore = spacingBefore
            p.lineSpacing = theme.bodySize * 0.28
            if ctx.alert != nil { p.tailIndent = -12 }
            return p
        }

        func baseAttrs(_ ctx: Ctx, color: NSColor? = nil, font: NSFont? = nil) -> [NSAttributedString.Key: Any] {
            [.font: font ?? theme.bodyFont, .foregroundColor: color ?? (ctx.quoteDepth > 0 && ctx.alert == nil ? theme.secondaryText : theme.text)]
        }

        func decorate(_ s: NSMutableAttributedString, ctx: Ctx) {
            let all = NSRange(location: 0, length: s.length)
            if ctx.quoteDepth > 0 { s.addAttribute(.mdQuote, value: "\(ctx.quoteID):\(ctx.quoteDepth)", range: all) }
            if let alert = ctx.alert { s.addAttribute(.mdAlert, value: alert, range: all) }
        }

        func alertColor(_ kind: String) -> NSColor {
            switch kind {
            case "tip": return theme.tip
            case "important": return theme.important
            case "warning": return theme.warning
            case "caution": return theme.caution
            default: return theme.note
            }
        }

        func lineAttr(_ r: Range<Int>) -> String { "\(r.lowerBound):\(r.upperBound)" }

        func symbolAttachment(_ name: String, color: NSColor? = nil, colors: [NSColor]? = nil, size: CGFloat) -> NSAttributedString {
            let config = NSImage.SymbolConfiguration(pointSize: size * 0.9, weight: .medium)
                .applying(.init(paletteColors: colors ?? [color ?? theme.text]))
            guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config) else {
                return NSAttributedString(string: "")
            }
            let a = NSTextAttachment()
            a.image = image
            let h = image.size.height
            a.bounds = CGRect(x: 0, y: -(h - size * 0.72) / 2 - 1, width: image.size.width, height: h)
            return NSAttributedString(attachment: a)
        }

        static func stripHTML(_ html: String) -> String {
            var s = html.replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: .regularExpression)
            s = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            return s.replacingOccurrences(of: "&nbsp;", with: " ").replacingOccurrences(of: "&amp;", with: "&")
                .replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
        }

        // MARK: Inlines

        struct InlineStyle {
            var bold = false
            var italic = false
            var strike = false
            var link: String?
        }

        func inlines(_ children: some Sequence<Markup>, ctx: Ctx, font: NSFont? = nil) -> NSAttributedString {
            let out = NSMutableAttributedString()
            for c in children { inline(c, ctx: ctx, style: InlineStyle(), font: font ?? theme.bodyFont, into: out) }
            return out
        }

        func inline(_ m: Markup, ctx: Ctx, style: InlineStyle, font base: NSFont, into out: NSMutableAttributedString) {
            func attrs(_ style: InlineStyle) -> [NSAttributedString.Key: Any] {
                var font = base
                let fm = NSFontManager.shared
                if style.bold { font = fm.convert(font, toHaveTrait: .boldFontMask) }
                if style.italic { font = fm.convert(font, toHaveTrait: .italicFontMask) }
                var a = baseAttrs(ctx, font: font)
                if style.strike {
                    a[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
                    a[.foregroundColor] = theme.secondaryText
                }
                if let link = style.link { a[.link] = link }
                return a
            }
            switch m {
            case let t as Markdown.Text:
                appendText(t.string, attrs: attrs(style), font: base, into: out)
            case let e as Emphasis:
                var s = style; s.italic = true
                for c in e.children { inline(c, ctx: ctx, style: s, font: base, into: out) }
            case let e as Strong:
                var s = style; s.bold = true
                for c in e.children { inline(c, ctx: ctx, style: s, font: base, into: out) }
            case let e as Strikethrough:
                var s = style; s.strike = true
                for c in e.children { inline(c, ctx: ctx, style: s, font: base, into: out) }
            case let code as InlineCode:
                var a = attrs(style)
                a[.font] = NSFont.monospacedSystemFont(ofSize: base.pointSize * 0.88, weight: .regular)
                a[.mdInlineCode] = true
                if style.link == nil { a[.foregroundColor] = theme.text }
                // Thin spaces give the rounded background room on both sides.
                out.append(NSAttributedString(string: "\u{2009}", attributes: attrs(style)))
                out.append(NSAttributedString(string: code.code, attributes: a))
                out.append(NSAttributedString(string: "\u{2009}", attributes: attrs(style)))
            case let link as Markdown.Link:
                var s = style; s.link = link.destination ?? ""
                for c in link.children { inline(c, ctx: ctx, style: s, font: base, into: out) }
            case let img as Markdown.Image:
                out.append(image(img, alt: img.plainText, style: attrs(style)))
            case is SoftBreak:
                out.append(NSAttributedString(string: " ", attributes: attrs(style)))
            case is LineBreak:
                out.append(NSAttributedString(string: "\u{2028}", attributes: attrs(style)))
            case let html as InlineHTML:
                if html.rawHTML.lowercased().hasPrefix("<br") {
                    out.append(NSAttributedString(string: "\u{2028}", attributes: attrs(style)))
                }
            default:
                for c in m.children { inline(c, ctx: ctx, style: style, font: base, into: out) }
            }
        }

        /// Plain text with inline `$math$` turned into images.
        func appendText(_ text: String, attrs: [NSAttributedString.Key: Any], font: NSFont, into out: NSMutableAttributedString) {
            guard text.contains("$"), let re = try? NSRegularExpression(pattern: #"(?<![\\$\w])\$(?!\s)([^$\n]+?)(?<!\s)\$(?![\w$])"#) else {
                out.append(NSAttributedString(string: text, attributes: attrs))
                return
            }
            let ns = text as NSString
            var cursor = 0
            for match in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                out.append(NSAttributedString(string: ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor)), attributes: attrs))
                let latex = ns.substring(with: match.range(at: 1))
                if let att = mathAttachment(latex, size: font.pointSize, color: attrs[.foregroundColor] as? NSColor ?? theme.text) {
                    out.append(att)
                } else {
                    out.append(NSAttributedString(string: ns.substring(with: match.range), attributes: attrs))
                }
                cursor = match.range.location + match.range.length
            }
            out.append(NSAttributedString(string: ns.substring(from: cursor), attributes: attrs))
        }

        func mathAttachment(_ latex: String, size: CGFloat, color: NSColor) -> NSAttributedString? {
            guard let image = MathBlockView.render(latex, size: size * 1.05, color: color, mode: .text) else { return nil }
            let a = NSTextAttachment()
            a.image = image
            a.bounds = CGRect(x: 0, y: -size * 0.17, width: image.size.width, height: image.size.height)
            return NSAttributedString(attachment: a)
        }

        func image(_ img: Markdown.Image, alt: String, style: [NSAttributedString.Key: Any]) -> NSAttributedString {
            guard let src = img.source, !src.isEmpty else { return NSAttributedString(string: alt, attributes: style) }
            var url: URL?
            if src.hasPrefix("/") { url = URL(fileURLWithPath: src) }
            else if src.hasPrefix("file://") { url = URL(string: src) }
            else if !src.contains("://"), let base = renderer.baseURL {
                url = base.appendingPathComponent(src.removingPercentEncoding ?? src).standardizedFileURL
            }
            guard let url, let image = NSImage(contentsOf: url) else {
                var a = style
                a[.foregroundColor] = theme.secondaryText
                return NSAttributedString(string: alt.isEmpty ? src : alt, attributes: a)
            }
            let maxW: CGFloat = 720
            var size = image.size
            if size.width > maxW { size = CGSize(width: maxW, height: size.height * maxW / size.width) }
            let a = NSTextAttachment()
            a.image = image
            a.bounds = CGRect(origin: .zero, size: size)
            return NSAttributedString(attachment: a)
        }
    }
}
