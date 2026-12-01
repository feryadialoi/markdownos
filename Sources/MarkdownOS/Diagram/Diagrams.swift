import AppKit

enum DiagramError: Error, LocalizedError {
    case unsupported(String)
    case syntax(line: Int, message: String)
    case empty

    var errorDescription: String? {
        switch self {
        case .unsupported(let type): return "\(type) diagrams are not supported yet"
        case .syntax(let line, let message): return "Line \(line): \(message)"
        case .empty: return "The diagram is empty"
        }
    }
}

/// Entry point for every diagram. Reads an optional theme directive, picks the parser,
/// and returns a Scene drawn with that theme.
@MainActor
enum Diagrams {
    /// `language` is the fence language (`mermaid`, `c4`, `c4plantuml`, `plantuml`).
    static func scene(source: String, language: String, theme base: ResolvedTheme) throws -> Scene {
        let (body, themeID) = extractThemeDirective(source)
        var theme = base
        if let themeID, let named = Theme.named(themeID) {
            theme = named.resolved(dark: base.dark, fontScale: base.scale)
        }
        let head = firstMeaningfulLine(body)
        let lang = language.lowercased()

        if lang == "c4" || lang == "c4plantuml" || lang == "plantuml" || head.hasPrefix("C4") {
            return try C4Diagram.scene(body, theme: theme)
        }
        let keyword = head.split(whereSeparator: { $0 == " " || $0 == "\t" }).first.map(String.init) ?? ""
        switch keyword {
        case "flowchart", "graph":
            return try Flowchart.scene(body, theme: theme)
        case "sequenceDiagram":
            return try SequenceDiagram.scene(body, theme: theme)
        case "classDiagram", "classDiagram-v2":
            return try ClassDiagram.scene(body, theme: theme)
        case "stateDiagram", "stateDiagram-v2":
            return try StateDiagram.scene(body, theme: theme)
        case "erDiagram":
            return try ERDiagram.scene(body, theme: theme)
        case "architecture-beta", "architecture":
            return try ArchitectureDiagram.scene(body, theme: theme)
        case "":
            throw DiagramError.empty
        default:
            throw DiagramError.unsupported(keyword)
        }
    }

    /// Supports `%%{ theme: ocean }%%` and Mermaid's `%%{init: {"theme": "ocean"}}%%`.
    /// The directive line is removed from the source.
    static func extractThemeDirective(_ source: String) -> (String, String?) {
        var themeID: String?
        var kept: [Substring] = []
        for line in source.split(separator: "\n", omittingEmptySubsequences: false) {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("%%{"), t.hasSuffix("}%%"),
               let m = t.range(of: #"theme["']?\s*:\s*["']?([A-Za-z0-9_ -]+)"#, options: .regularExpression) {
                let match = String(t[m])
                if let colon = match.firstIndex(of: ":") {
                    themeID = match[match.index(after: colon)...]
                        .trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
                }
                continue
            }
            kept.append(line)
        }
        return (kept.joined(separator: "\n"), themeID)
    }

    /// First line that is not blank, a comment or a directive.
    static func firstMeaningfulLine(_ source: String) -> String {
        var inFrontMatter = false
        var sawContent = false
        for line in source.split(separator: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t == "---" && (!sawContent || inFrontMatter) {
                inFrontMatter.toggle()
                sawContent = true
                continue
            }
            if inFrontMatter { continue }
            if t.isEmpty || t.hasPrefix("%%") || t.hasPrefix("'") || t.hasPrefix("@") || t.hasPrefix("!") { continue }
            return t
        }
        return ""
    }
}

/// Shared metrics so every diagram type looks like part of one family.
/// Diagram builders must take sizes, fonts, radii and strokes from here.
@MainActor
struct DiagramStyle {
    let theme: ResolvedTheme

    init(_ theme: ResolvedTheme) { self.theme = theme }

    // Type
    var titleFont: NSFont { theme.diagramFont(16, .semibold) }
    var nodeFont: NSFont { theme.diagramFont(13, .medium) }
    var nodeSecondaryFont: NSFont { theme.diagramFont(11.5) }
    var edgeLabelFont: NSFont { theme.diagramFont(11.5) }
    var clusterTitleFont: NSFont { theme.diagramFont(12, .semibold) }
    var monoFont: NSFont { .monospacedSystemFont(ofSize: 11.5, weight: .regular) }
    var monoBoldFont: NSFont { .monospacedSystemFont(ofSize: 11.5, weight: .semibold) }

    // Metrics
    let cornerRadius: CGFloat = 8
    let clusterRadius: CGFloat = 10
    let nodePadding = CGSize(width: 16, height: 10)
    let nodeMinSize = CGSize(width: 72, height: 40)
    let maxLabelWidth: CGFloat = 200
    let margin: CGFloat = 16
    let strokeWidth: CGFloat = 1.2
    let edgeWidth: CGFloat = 1.3
    let nodeSpacing: CGFloat = 44
    let rankSpacing: CGFloat = 58

    // Strokes
    var nodeStroke: StrokeStyle { StrokeStyle(color: theme.nodeStroke, width: strokeWidth) }
    var altStroke: StrokeStyle { StrokeStyle(color: theme.altStroke, width: strokeWidth) }
    var clusterStroke: StrokeStyle { StrokeStyle(color: theme.clusterStroke, width: 1, dash: []) }
    var edgeStroke: StrokeStyle { StrokeStyle(color: theme.edge, width: edgeWidth) }
    var dashedEdge: StrokeStyle { StrokeStyle(color: theme.edge, width: edgeWidth, dash: [5, 4]) }
    var thickEdge: StrokeStyle { StrokeStyle(color: theme.edge, width: 2.4) }

    /// Node label text (centered, wraps at maxLabelWidth).
    func nodeLabel(_ text: String, color: NSColor? = nil, font: NSFont? = nil) -> NSAttributedString {
        SceneText.string(text, font ?? nodeFont, color ?? theme.nodeText)
    }

    /// Edge label text; drawn on a background chip of `edgeLabelBackground`.
    func edgeLabel(_ text: String) -> NSAttributedString {
        SceneText.string(text, edgeLabelFont, theme.secondaryText)
    }
    var edgeLabelBackground: NSColor { theme.background }

    func measure(_ s: NSAttributedString, maxWidth: CGFloat? = nil) -> CGSize {
        SceneText.measure(s, maxWidth: maxWidth ?? maxLabelWidth)
    }

    /// A node box size for a label, honoring padding and minimum size.
    func nodeSize(for label: NSAttributedString, extra: CGSize = .zero) -> CGSize {
        let t = measure(label)
        return CGSize(width: max(nodeMinSize.width, t.width + nodePadding.width * 2 + extra.width),
                      height: max(nodeMinSize.height, t.height + nodePadding.height * 2 + extra.height))
    }

    /// Optional title at the top of a diagram. Returns the height used.
    func title(_ text: String, width: CGFloat) -> (NSAttributedString, CGFloat) {
        let s = SceneText.string(text, titleFont, theme.text, align: .left)
        return (s, measure(s, maxWidth: max(width, 200)).height + 14)
    }

    /// Moves every item so the content's bounding box starts at `margin`, and sets the size.
    /// Builders lay out in any coordinate space and call this last.
    func finish(_ scene: inout Scene, contentBounds: CGRect, titleText: String? = nil) {
        var dy: CGFloat = 0
        var items = scene.items
        if let titleText, !titleText.isEmpty {
            let (s, h) = title(titleText, width: contentBounds.width)
            items.insert(.text(s, rect: CGRect(x: contentBounds.minX, y: contentBounds.minY - h,
                                               width: max(contentBounds.width, measure(s, maxWidth: 10_000).width + 4), height: h - 14),
                               background: nil), at: 0)
            dy = h
        }
        let ox = margin - contentBounds.minX
        let oy = margin + dy - contentBounds.minY
        scene.items = items.map { $0.offsetBy(dx: ox, dy: oy) }
        scene.size = CGSize(width: contentBounds.width + margin * 2, height: contentBounds.height + dy + margin * 2)
        scene.background = theme.background
    }
}

extension SceneItem {
    func offsetBy(dx: CGFloat, dy: CGFloat) -> SceneItem {
        switch self {
        case let .shape(kind, rect, fill, stroke, shadow):
            return .shape(kind, rect: rect.offsetBy(dx: dx, dy: dy), fill: fill, stroke: stroke, shadow: shadow)
        case let .line(points, curved, stroke, start, end):
            return .line(points: points.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }, curved: curved, stroke: stroke, start: start, end: end)
        case let .text(s, rect, bg):
            return .text(s, rect: rect.offsetBy(dx: dx, dy: dy), background: bg)
        case let .path(path, fill, stroke):
            var t = CGAffineTransform(translationX: dx, y: dy)
            return .path(path.copy(using: &t) ?? path, fill: fill, stroke: stroke)
        }
    }
}
