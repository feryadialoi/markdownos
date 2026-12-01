import AppKit

/// Find in page across every text run and code block: ⌘F, Return / ⇧Return, Esc.
@MainActor
final class FindBar: NSView, NSSearchFieldDelegate {
    weak var controller: DocumentController?
    private let field = NSSearchField()
    private let count = NSTextField(labelWithString: "")
    private var prev: ChipButton!
    private var next: ChipButton!
    private var done: NSButton!
    private var matches: [(NSView, NSRange)] = []
    private var index = 0
    private var effect = NSVisualEffectView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        effect.material = .headerView
        effect.blendingMode = .withinWindow
        effect.translatesAutoresizingMaskIntoConstraints = false
        addSubview(effect)
        field.placeholderString = "Find"
        field.delegate = self
        field.sendsSearchStringImmediately = true
        field.target = self
        field.action = #selector(search)
        prev = ChipButton(symbol: "chevron.up", tooltip: "Previous (⇧↩)", target: self, action: #selector(previous))
        next = ChipButton(symbol: "chevron.down", tooltip: "Next (↩)", target: self, action: #selector(nextMatch))
        done = NSButton(title: "Done", target: self, action: #selector(close))
        done.bezelStyle = .rounded
        done.controlSize = .small
        count.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        for v in [field, count, prev!, next!, done!] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 38),
            effect.topAnchor.constraint(equalTo: topAnchor), effect.bottomAnchor.constraint(equalTo: bottomAnchor),
            effect.leadingAnchor.constraint(equalTo: leadingAnchor), effect.trailingAnchor.constraint(equalTo: trailingAnchor),
            field.centerYAnchor.constraint(equalTo: centerYAnchor),
            field.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            field.widthAnchor.constraint(equalToConstant: 280),
            count.centerYAnchor.constraint(equalTo: centerYAnchor),
            count.leadingAnchor.constraint(equalTo: field.trailingAnchor, constant: 10),
            prev.centerYAnchor.constraint(equalTo: centerYAnchor),
            prev.leadingAnchor.constraint(equalTo: count.trailingAnchor, constant: 8),
            next.centerYAnchor.constraint(equalTo: centerYAnchor),
            next.leadingAnchor.constraint(equalTo: prev.trailingAnchor, constant: 2),
            done.centerYAnchor.constraint(equalTo: centerYAnchor),
            done.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.separatorColor.setFill()
        CGRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
    }

    func apply(_ t: ResolvedTheme) {
        count.textColor = t.secondaryText
        prev?.tint = t.secondaryText
        next?.tint = t.secondaryText
    }

    func focus() {
        window?.makeFirstResponder(field)
        field.selectText(nil)
        if !field.stringValue.isEmpty { search() }
    }

    func documentChanged() {
        guard !isHidden, !field.stringValue.isEmpty else { return }
        let keep = index
        search()
        if !matches.isEmpty { index = min(keep, matches.count - 1); show() }
    }

    @objc private func search() {
        guard let controller else { return }
        let needle = field.stringValue
        matches = []
        index = 0
        for (view, text) in controller.searchables() {
            var found: [NSRange] = []
            if !needle.isEmpty {
                let ns = text as NSString
                var r = NSRange(location: 0, length: ns.length)
                while true {
                    let m = ns.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive], range: r)
                    if m.location == NSNotFound { break }
                    found.append(m)
                    r = NSRange(location: NSMaxRange(m), length: ns.length - NSMaxRange(m))
                }
            }
            matches.append(contentsOf: found.map { (view, $0) })
        }
        show()
    }

    private func show() {
        guard let controller else { return }
        let current = matches.indices.contains(index) ? matches[index] : nil
        var byView: [ObjectIdentifier: (NSView, [NSRange])] = [:]
        for (v, _) in controller.searchables() { byView[ObjectIdentifier(v)] = (v, []) }
        for (v, r) in matches { byView[ObjectIdentifier(v)]?.1.append(r) }
        for (_, entry) in byView {
            let cur = current.flatMap { $0.0 === entry.0 ? $0.1 : nil }
            controller.highlight(view: entry.0, ranges: entry.1, current: cur)
        }
        if let current { controller.reveal(view: current.0, range: current.1) }
        count.stringValue = field.stringValue.isEmpty ? "" : (matches.isEmpty ? "No matches" : "\(index + 1) of \(matches.count)")
    }

    @objc private func nextMatch() {
        guard !matches.isEmpty else { return }
        index = (index + 1) % matches.count
        show()
    }

    @objc private func previous() {
        guard !matches.isEmpty else { return }
        index = (index - 1 + matches.count) % matches.count
        show()
    }

    @objc func close() {
        field.stringValue = ""
        matches = []
        show()
        isHidden = true
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            if NSEvent.modifierFlags.contains(.shift) { previous() } else { nextMatch() }
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            close()
            return true
        default:
            return false
        }
    }
}
