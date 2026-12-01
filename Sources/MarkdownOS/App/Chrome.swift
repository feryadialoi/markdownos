import AppKit

/// Flat, compact window chrome in the style of the Rex terminal: thin monochrome icons,
/// small labels, quiet pill selection, surfaces that match the document.
enum Chrome {
    static func icon(_ name: String, _ label: String, size: CGFloat = 12.5) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: label)?
            .withSymbolConfiguration(.init(pointSize: size, weight: .regular))
    }
}

/// Two or more text segments; the selected one sits on a soft pill.
@MainActor
final class PillSwitch: NSView {
    private var buttons: [NSButton] = []
    private(set) var selected = 0
    var onChange: ((Int) -> Void)?
    private var theme: ResolvedTheme

    init(titles: [String], tooltips: [String], theme: ResolvedTheme) {
        self.theme = theme
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 7
        for (i, t) in titles.enumerated() {
            let b = NSButton(title: t, target: self, action: #selector(tap(_:)))
            b.isBordered = false
            b.tag = i
            b.toolTip = tooltips[safe: i]
            b.wantsLayer = true
            b.layer?.cornerRadius = 5
            buttons.append(b)
            addSubview(b)
        }
        apply(theme)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var intrinsicContentSize: NSSize {
        let w = buttons.reduce(CGFloat(6)) { $0 + labelWidth($1.title) + 2 }
        return NSSize(width: w, height: 24)
    }

    private func labelWidth(_ t: String) -> CGFloat {
        ceil((t as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11.5, weight: .medium)]).width) + 20
    }

    override func layout() {
        super.layout()
        var x: CGFloat = 3
        for b in buttons {
            let w = labelWidth(b.title)
            b.frame = CGRect(x: x, y: 3, width: w, height: bounds.height - 6)
            x += w + 2
        }
    }

    func select(_ i: Int) {
        selected = i
        apply(theme)
    }

    func apply(_ t: ResolvedTheme) {
        theme = t
        layer?.backgroundColor = t.surface.cgColor
        layer?.borderColor = t.border.cgColor
        layer?.borderWidth = 1
        for b in buttons {
            let on = b.tag == selected
            b.layer?.backgroundColor = on ? t.surfaceStrong.cgColor : NSColor.clear.cgColor
            b.attributedTitle = NSAttributedString(string: b.title, attributes: [
                .font: NSFont.systemFont(ofSize: 11.5, weight: .medium),
                .foregroundColor: on ? t.text : t.tertiaryText,
            ])
        }
    }

    @objc private func tap(_ sender: NSButton) {
        guard sender.tag != selected else { return }
        select(sender.tag)
        onChange?(sender.tag)
    }
}
