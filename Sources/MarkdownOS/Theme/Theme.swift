import AppKit

/// One color in a theme: a light and a dark value, picked by the current appearance.
struct ThemeColor {
    let light: NSColor
    let dark: NSColor

    init(_ light: UInt32, _ dark: UInt32) {
        self.light = NSColor(hex: light)
        self.dark = NSColor(hex: dark)
    }

    init(light: NSColor, dark: NSColor) {
        self.light = light
        self.dark = dark
    }

    func resolve(_ dark: Bool) -> NSColor { dark ? self.dark : self.light }
}

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xff) / 255,
                  green: CGFloat((hex >> 8) & 0xff) / 255,
                  blue: CGFloat(hex & 0xff) / 255,
                  alpha: alpha)
    }

    func mixed(with other: NSColor, _ amount: CGFloat) -> NSColor {
        let a = usingColorSpace(.sRGB) ?? self
        let b = other.usingColorSpace(.sRGB) ?? other
        return NSColor(srgbRed: a.redComponent + (b.redComponent - a.redComponent) * amount,
                       green: a.greenComponent + (b.greenComponent - a.greenComponent) * amount,
                       blue: a.blueComponent + (b.blueComponent - a.blueComponent) * amount,
                       alpha: a.alphaComponent + (b.alphaComponent - a.alphaComponent) * amount)
    }
}

/// A named theme. Every renderer (text, code, tables, Mermaid, C4, OpenAPI) draws from it,
/// so a document looks like one product.
struct Theme {
    let id: String
    let name: String

    // Document
    let background: ThemeColor
    let text: ThemeColor
    let secondaryText: ThemeColor
    let tertiaryText: ThemeColor
    let accent: ThemeColor
    let border: ThemeColor
    let surface: ThemeColor          // cards, table headers, code blocks
    let surfaceStrong: ThemeColor    // inline code, chips

    // Diagrams
    let nodeFill: ThemeColor
    let nodeStroke: ThemeColor
    let nodeText: ThemeColor
    let altFill: ThemeColor          // second node family (decisions, external, notes)
    let altStroke: ThemeColor
    let altText: ThemeColor
    let clusterFill: ThemeColor
    let clusterStroke: ThemeColor
    let edge: ThemeColor
    let noteFill: ThemeColor
    let noteStroke: ThemeColor

    // C4 element families
    let c4Person: ThemeColor
    let c4System: ThemeColor
    let c4Container: ThemeColor
    let c4Component: ThemeColor
    let c4External: ThemeColor
    let c4Text: ThemeColor           // text on C4 fills
    let c4ComponentText: ThemeColor  // text on the light component fill

    // Syntax
    let synKeyword: ThemeColor
    let synString: ThemeColor
    let synNumber: ThemeColor
    let synComment: ThemeColor
    let synType: ThemeColor
    let synFunction: ThemeColor
    let synAdded: ThemeColor
    let synRemoved: ThemeColor

    // Alerts
    let note: ThemeColor
    let tip: ThemeColor
    let important: ThemeColor
    let warning: ThemeColor
    let caution: ThemeColor

    func resolved(dark: Bool, fontScale: CGFloat = 1) -> ResolvedTheme {
        ResolvedTheme(theme: self, dark: dark, scale: fontScale)
    }
}

/// A theme with the appearance and font scale applied: plain NSColors and NSFonts.
struct ResolvedTheme {
    let theme: Theme
    let dark: Bool
    let scale: CGFloat

    private func c(_ t: ThemeColor) -> NSColor { t.resolve(dark) }

    var background: NSColor { c(theme.background) }
    var text: NSColor { c(theme.text) }
    var secondaryText: NSColor { c(theme.secondaryText) }
    var tertiaryText: NSColor { c(theme.tertiaryText) }
    var accent: NSColor { c(theme.accent) }
    var border: NSColor { c(theme.border) }
    var surface: NSColor { c(theme.surface) }
    var surfaceStrong: NSColor { c(theme.surfaceStrong) }

    var nodeFill: NSColor { c(theme.nodeFill) }
    var nodeStroke: NSColor { c(theme.nodeStroke) }
    var nodeText: NSColor { c(theme.nodeText) }
    var altFill: NSColor { c(theme.altFill) }
    var altStroke: NSColor { c(theme.altStroke) }
    var altText: NSColor { c(theme.altText) }
    var clusterFill: NSColor { c(theme.clusterFill) }
    var clusterStroke: NSColor { c(theme.clusterStroke) }
    var edge: NSColor { c(theme.edge) }
    var noteFill: NSColor { c(theme.noteFill) }
    var noteStroke: NSColor { c(theme.noteStroke) }

    var c4Person: NSColor { c(theme.c4Person) }
    var c4System: NSColor { c(theme.c4System) }
    var c4Container: NSColor { c(theme.c4Container) }
    var c4Component: NSColor { c(theme.c4Component) }
    var c4External: NSColor { c(theme.c4External) }
    var c4Text: NSColor { c(theme.c4Text) }
    var c4ComponentText: NSColor { c(theme.c4ComponentText) }

    var synKeyword: NSColor { c(theme.synKeyword) }
    var synString: NSColor { c(theme.synString) }
    var synNumber: NSColor { c(theme.synNumber) }
    var synComment: NSColor { c(theme.synComment) }
    var synType: NSColor { c(theme.synType) }
    var synFunction: NSColor { c(theme.synFunction) }
    var synAdded: NSColor { c(theme.synAdded) }
    var synRemoved: NSColor { c(theme.synRemoved) }

    var note: NSColor { c(theme.note) }
    var tip: NSColor { c(theme.tip) }
    var important: NSColor { c(theme.important) }
    var warning: NSColor { c(theme.warning) }
    var caution: NSColor { c(theme.caution) }

    // MARK: Type

    var bodySize: CGFloat { 15 * scale }
    var bodyFont: NSFont { .systemFont(ofSize: bodySize) }
    var codeSize: CGFloat { 12.5 * scale }
    var codeFont: NSFont { .monospacedSystemFont(ofSize: codeSize, weight: .regular) }
    func font(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        .systemFont(ofSize: size * scale, weight: weight)
    }
    func mono(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        .monospacedSystemFont(ofSize: size * scale, weight: weight)
    }

    /// Diagram text does not follow the document font scale: diagrams zoom on their own.
    func diagramFont(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        .systemFont(ofSize: size, weight: weight)
    }
}

// MARK: - Presets

extension Theme {
    static let all: [Theme] = [graphite, ocean, forest, paper, classic]

    static func named(_ id: String) -> Theme? {
        all.first { $0.id.caseInsensitiveCompare(id) == .orderedSame || $0.name.caseInsensitiveCompare(id) == .orderedSame }
    }

    /// Neutral grays with a blue accent, close to the system look.
    static let graphite = Theme(
        id: "graphite", name: "Graphite",
        background: .init(0xFFFFFF, 0x1E1E20),
        text: .init(0x1D1D1F, 0xE8E8ED),
        secondaryText: .init(0x6E6E73, 0x98989F),
        tertiaryText: .init(0xA1A1A6, 0x6C6C70),
        accent: .init(0x0A66D8, 0x4C9BFF),
        border: .init(0xE3E3E8, 0x38383C),
        surface: .init(0xF6F6F8, 0x262628),
        surfaceStrong: .init(0xEDEDF0, 0x313134),
        nodeFill: .init(0xF2F5FA, 0x2A2F38),
        nodeStroke: .init(0x8E9AAF, 0x6B778C),
        nodeText: .init(0x1D1D1F, 0xE8E8ED),
        altFill: .init(0xFFFFFF, 0x232326),
        altStroke: .init(0xB4B4BC, 0x5A5A60),
        altText: .init(0x3A3A3C, 0xC7C7CC),
        clusterFill: .init(0xFAFAFC, 0x222224),
        clusterStroke: .init(0xC7C7CE, 0x48484E),
        edge: .init(0x6E7787, 0x8E96A6),
        noteFill: .init(0xFFF8E1, 0x3A3422),
        noteStroke: .init(0xE6C766, 0x8C7A3C),
        c4Person: .init(0x1F4E8C, 0x2E5FA3),
        c4System: .init(0x2F6FC4, 0x3A7AD0),
        c4Container: .init(0x4C8EDA, 0x4A86CF),
        c4Component: .init(0xA9CBF2, 0x7FA9DC),
        c4External: .init(0x8E8E93, 0x5E5E63),
        c4Text: .init(0xFFFFFF, 0xFFFFFF),
        c4ComponentText: .init(0x102A4C, 0x0E1F36),
        synKeyword: .init(0xAD3DA4, 0xFF7AB2),
        synString: .init(0xC41A16, 0xFF8170),
        synNumber: .init(0x1C00CF, 0xD9C97C),
        synComment: .init(0x8A8A8E, 0x7F8C98),
        synType: .init(0x3900A0, 0xDABAFF),
        synFunction: .init(0x326D74, 0x67B7A4),
        synAdded: .init(0x1F883D, 0x56D364),
        synRemoved: .init(0xCF222E, 0xF85149),
        note: .init(0x0969DA, 0x4C9BFF),
        tip: .init(0x1A7F37, 0x3FB950),
        important: .init(0x8250DF, 0xA371F7),
        warning: .init(0x9A6700, 0xD29922),
        caution: .init(0xCF222E, 0xF85149))

    /// Cool blues and teals.
    static let ocean = Theme(
        id: "ocean", name: "Ocean",
        background: .init(0xFBFDFF, 0x111821),
        text: .init(0x14202E, 0xDCE6F0),
        secondaryText: .init(0x58687A, 0x8DA0B3),
        tertiaryText: .init(0x9AA8B6, 0x5D6E7F),
        accent: .init(0x0077B6, 0x48B5E8),
        border: .init(0xDCE6EF, 0x243241),
        surface: .init(0xF2F7FB, 0x16212C),
        surfaceStrong: .init(0xE6EFF6, 0x1E2B39),
        nodeFill: .init(0xE6F3FA, 0x15344A),
        nodeStroke: .init(0x4A97C2, 0x3E8DBA),
        nodeText: .init(0x0E2A3D, 0xDDEEF8),
        altFill: .init(0xFFFFFF, 0x152230),
        altStroke: .init(0x9FB8CC, 0x3A5166),
        altText: .init(0x2C3E50, 0xB9CBDB),
        clusterFill: .init(0xF5FAFD, 0x131D27),
        clusterStroke: .init(0xA9C6DA, 0x2E465B),
        edge: .init(0x5B7A92, 0x7E9DB5),
        noteFill: .init(0xFFF6DC, 0x332D1E),
        noteStroke: .init(0xE2BE5A, 0x7F6B36),
        c4Person: .init(0x0B3D5C, 0x125277),
        c4System: .init(0x0E6BA0, 0x1677AE),
        c4Container: .init(0x2A93C9, 0x2589BE),
        c4Component: .init(0x9FD3EE, 0x6CB6DD),
        c4External: .init(0x7D8C99, 0x4E5D6A),
        c4Text: .init(0xFFFFFF, 0xFFFFFF),
        c4ComponentText: .init(0x0A2A3D, 0x08202F),
        synKeyword: .init(0x0B6BC2, 0x6CB8FF),
        synString: .init(0x0C7C59, 0x7FD1AE),
        synNumber: .init(0xB35A00, 0xF0B46A),
        synComment: .init(0x7C8C9C, 0x62788D),
        synType: .init(0x7A3EB0, 0xC4A3FF),
        synFunction: .init(0x00838F, 0x5ED3DF),
        synAdded: .init(0x1A7F5A, 0x4FD39A),
        synRemoved: .init(0xC0392B, 0xF5776A),
        note: .init(0x0077B6, 0x48B5E8),
        tip: .init(0x0C7C59, 0x4FD39A),
        important: .init(0x6F42C1, 0xB08CFF),
        warning: .init(0xB06D00, 0xE0A93B),
        caution: .init(0xC0392B, 0xF5776A))

    /// Green-gray neutrals with one teal accent.
    static let forest = Theme(
        id: "forest", name: "Forest",
        background: .init(0xFBFCFB, 0x161A19),
        text: .init(0x1D2422, 0xDFE6E3),
        secondaryText: .init(0x5F6B67, 0x94A19C),
        tertiaryText: .init(0x9AA6A2, 0x66736E),
        accent: .init(0x0F8B8D, 0x3CC2C0),
        border: .init(0xDFE5E2, 0x2B3331),
        surface: .init(0xF3F6F4, 0x1D2321),
        surfaceStrong: .init(0xE8EEEB, 0x252D2A),
        nodeFill: .init(0xE5F2F0, 0x1C3532),
        nodeStroke: .init(0x5FA59F, 0x3F8E87),
        nodeText: .init(0x10302C, 0xD9EFEB),
        altFill: .init(0xFFFFFF, 0x1A201E),
        altStroke: .init(0xAEBDB7, 0x46524E),
        altText: .init(0x2E3A36, 0xC2CFCA),
        clusterFill: .init(0xF6F9F7, 0x1A1F1D),
        clusterStroke: .init(0xB8C7C1, 0x3A4541),
        edge: .init(0x66756F, 0x8FA09A),
        noteFill: .init(0xFFF7DE, 0x35301F),
        noteStroke: .init(0xE0C063, 0x80703A),
        c4Person: .init(0x0E4D49, 0x13615C),
        c4System: .init(0x157A73, 0x1A8A82),
        c4Container: .init(0x2FA198, 0x2B958C),
        c4Component: .init(0xA6DCD5, 0x77BFB6),
        c4External: .init(0x7F8A86, 0x525C58),
        c4Text: .init(0xFFFFFF, 0xFFFFFF),
        c4ComponentText: .init(0x0B302C, 0x072320),
        synKeyword: .init(0x8E3B9E, 0xE38AF0),
        synString: .init(0x2E7D32, 0x9BD68F),
        synNumber: .init(0xB05A00, 0xE8B062),
        synComment: .init(0x86928E, 0x6B7A75),
        synType: .init(0x0F6E70, 0x5FD3CF),
        synFunction: .init(0x245F9E, 0x7FB4F0),
        synAdded: .init(0x2E9D6A, 0x4CC38A),
        synRemoved: .init(0xC8432F, 0xEF6F5C),
        note: .init(0x2F7FD1, 0x64A6F0),
        tip: .init(0x2E9D6A, 0x4CC38A),
        important: .init(0x8A63D2, 0xA88BF0),
        warning: .init(0xB7791F, 0xE0A74A),
        caution: .init(0xC8432F, 0xEF6F5C))

    /// Warm paper with ink-like diagrams.
    static let paper = Theme(
        id: "paper", name: "Paper",
        background: .init(0xFBF8F2, 0x1C1A17),
        text: .init(0x2B2722, 0xE6E0D6),
        secondaryText: .init(0x6F675C, 0xA39A8C),
        tertiaryText: .init(0xA79F92, 0x6F675C),
        accent: .init(0xB4532A, 0xE3895E),
        border: .init(0xE7E0D3, 0x34302A),
        surface: .init(0xF4EFE6, 0x24211D),
        surfaceStrong: .init(0xEDE6D9, 0x2E2A25),
        nodeFill: .init(0xFFFDF8, 0x2A2621),
        nodeStroke: .init(0x5A5247, 0xA39A8C),
        nodeText: .init(0x2B2722, 0xE6E0D6),
        altFill: .init(0xF3ECDF, 0x312C25),
        altStroke: .init(0x8C8273, 0x7A7163),
        altText: .init(0x3D372F, 0xD2CABD),
        clusterFill: .init(0xF7F2E9, 0x221F1B),
        clusterStroke: .init(0xB9AE9C, 0x4D463D),
        edge: .init(0x5A5247, 0xA39A8C),
        noteFill: .init(0xFCEFC7, 0x3A3222),
        noteStroke: .init(0xD8B65A, 0x857141),
        c4Person: .init(0x7A3418, 0x8A4220),
        c4System: .init(0xB4532A, 0xB85F35),
        c4Container: .init(0xD27A4D, 0xC77447),
        c4Component: .init(0xF2C9AE, 0xD9A383),
        c4External: .init(0x8C8273, 0x5E574D),
        c4Text: .init(0xFFFFFF, 0xFFFFFF),
        c4ComponentText: .init(0x4A1F0C, 0x2E1407),
        synKeyword: .init(0xA0336B, 0xE88AB8),
        synString: .init(0x5B7A1E, 0xB4CE7A),
        synNumber: .init(0xB4532A, 0xE8A07A),
        synComment: .init(0x9A9081, 0x7D7466),
        synType: .init(0x7B4FA0, 0xC6A6E6),
        synFunction: .init(0x1F6F8B, 0x7CC0D8),
        synAdded: .init(0x4F7F1E, 0x9ACB6A),
        synRemoved: .init(0xB0372A, 0xE57A6C),
        note: .init(0x2F6FA8, 0x7AAEE0),
        tip: .init(0x4F7F1E, 0x9ACB6A),
        important: .init(0x7B4FA0, 0xC6A6E6),
        warning: .init(0xA8740F, 0xE0AE4F),
        caution: .init(0xB0372A, 0xE57A6C))

    /// The classic C4 palette, with neutral surroundings.
    static let classic = Theme(
        id: "classic", name: "C4 Classic",
        background: .init(0xFFFFFF, 0x1B1D21),
        text: .init(0x1F2328, 0xE6E8EB),
        secondaryText: .init(0x656D76, 0x9BA3AD),
        tertiaryText: .init(0xA0A7B0, 0x666E78),
        accent: .init(0x1168BD, 0x5A9EE8),
        border: .init(0xE1E4E8, 0x33373D),
        surface: .init(0xF6F8FA, 0x22252A),
        surfaceStrong: .init(0xEDF0F3, 0x2C3036),
        nodeFill: .init(0xDCEBFB, 0x1C3554),
        nodeStroke: .init(0x438DD5, 0x438DD5),
        nodeText: .init(0x0B2D52, 0xDCEBFB),
        altFill: .init(0xFFFFFF, 0x22262C),
        altStroke: .init(0xA0A7B0, 0x565D66),
        altText: .init(0x30363D, 0xC9D1D9),
        clusterFill: .init(0xFAFBFC, 0x1F2226),
        clusterStroke: .init(0xA0A7B0, 0x4A5058),
        edge: .init(0x707070, 0x9BA3AD),
        noteFill: .init(0xFFF8C5, 0x3A3520),
        noteStroke: .init(0xD4A72C, 0x8A7330),
        c4Person: .init(0x08427B, 0x0B4F92),
        c4System: .init(0x1168BD, 0x1168BD),
        c4Container: .init(0x438DD5, 0x438DD5),
        c4Component: .init(0x85BBF0, 0x6AA6E0),
        c4External: .init(0x999999, 0x666666),
        c4Text: .init(0xFFFFFF, 0xFFFFFF),
        c4ComponentText: .init(0x0B1A2A, 0x07111C),
        synKeyword: .init(0xCF222E, 0xFF7B72),
        synString: .init(0x0A3069, 0xA5D6FF),
        synNumber: .init(0x0550AE, 0x79C0FF),
        synComment: .init(0x6E7781, 0x8B949E),
        synType: .init(0x953800, 0xFFA657),
        synFunction: .init(0x8250DF, 0xD2A8FF),
        synAdded: .init(0x1A7F37, 0x3FB950),
        synRemoved: .init(0xCF222E, 0xF85149),
        note: .init(0x0969DA, 0x58A6FF),
        tip: .init(0x1A7F37, 0x3FB950),
        important: .init(0x8250DF, 0xA371F7),
        warning: .init(0x9A6700, 0xD29922),
        caution: .init(0xCF222E, 0xF85149))
}

// MARK: - Current theme

extension Notification.Name {
    static let themeChanged = Notification.Name("MarkdownOS.themeChanged")
}

@MainActor
enum ThemeStore {
    static var current: Theme {
        Theme.named(Prefs.themeID) ?? .graphite
    }

    static func resolved(for view: NSView? = nil) -> ResolvedTheme {
        let appearance = view?.effectiveAppearance ?? NSApplication.shared.effectiveAppearance
        let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return current.resolved(dark: dark, fontScale: CGFloat(Prefs.zoom))
    }

    static func select(_ id: String) {
        Prefs.themeID = id
        NotificationCenter.default.post(name: .themeChanged, object: nil)
    }
}
