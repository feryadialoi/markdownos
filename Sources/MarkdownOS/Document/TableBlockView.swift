import AppKit

/// Table that copies its selected rows (or every row) as TSV.
final class CopyingTableView: NSTableView {
    var tsv: ((IndexSet) -> String)?

    @objc func copy(_ sender: Any?) {
        guard let tsv else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(tsv(selectedRowIndexes), forType: .string)
    }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(copy(_:)) { return true }
        return super.validateUserInterfaceItem(item)
    }
}

/// Header cell drawn with theme colors instead of the stock gradient.
final class ThemedHeaderCell: NSTableHeaderCell {
    var fill: NSColor = .clear
    var separator: NSColor = .separatorColor
    var textColor2: NSColor = .labelColor
    var alignmentForText: NSTextAlignment = .left

    override func draw(withFrame cellFrame: NSRect, in controlView: NSView) {
        fill.setFill()
        cellFrame.fill()
        separator.setFill()
        CGRect(x: cellFrame.minX, y: cellFrame.maxY - 1, width: cellFrame.width, height: 1).fill()
        CGRect(x: cellFrame.maxX - 1, y: cellFrame.minY + 6, width: 1, height: cellFrame.height - 12).fill()
        drawInterior(withFrame: cellFrame, in: controlView)
    }

    override func drawInterior(withFrame cellFrame: NSRect, in controlView: NSView) {
        let s = NSMutableAttributedString(attributedString: attributedStringValue)
        s.addAttribute(.foregroundColor, value: textColor2, range: NSRange(location: 0, length: s.length))
        let p = NSMutableParagraphStyle(); p.alignment = alignmentForText; p.lineBreakMode = .byTruncatingTail
        s.addAttribute(.paragraphStyle, value: p, range: NSRange(location: 0, length: s.length))
        let h = s.size().height
        var r = cellFrame.insetBy(dx: 12, dy: 0)
        r.origin.y = cellFrame.minY + (cellFrame.height - h) / 2 - 0.5
        r.size.height = h
        s.draw(in: r)
    }
}

@MainActor
final class TableBlockView: NSView, BlockView, NSTableViewDataSource, NSTableViewDelegate {
    var onHeightChange: (() -> Void)?
    let sourceText: String
    private var content: TableContent
    private var rows: [[NSAttributedString]]
    private var context: BlockContext
    private let scroll = HorizontalScrollView()
    private let table = CopyingTableView()
    private var copyButton: ChipButton!
    private var fitted = false
    private var lastWidth: CGFloat = 0
    private let cellPad = CGSize(width: 12, height: 7)
    private let headerHeight: CGFloat = 32

    init(_ content: TableContent, markdown: String, context: BlockContext) {
        self.content = content
        self.rows = content.rows
        self.sourceText = markdown
        self.context = context
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.borderWidth = 1
        layer?.masksToBounds = true

        for (i, header) in content.header.enumerated() {
            let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("c\(i)"))
            let cell = ThemedHeaderCell()
            cell.attributedStringValue = header
            col.headerCell = cell
            col.minWidth = 48
            col.resizingMask = .userResizingMask
            col.sortDescriptorPrototype = NSSortDescriptor(key: "c\(i)", ascending: true)
            table.addTableColumn(col)
        }
        table.dataSource = self
        table.delegate = self
        table.style = .plain
        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.intercellSpacing = .zero
        table.gridStyleMask = [.solidHorizontalGridLineMask]
        table.allowsMultipleSelection = true
        table.allowsColumnReordering = false
        table.usesAutomaticRowHeights = false
        table.selectionHighlightStyle = .regular
        table.headerView?.frame.size.height = headerHeight
        table.tsv = { [weak self] sel in self?.tsv(sel) ?? "" }
        scroll.documentView = table
        scroll.hasHorizontalScroller = true
        scroll.hasVerticalScroller = false
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.drawsBackground = false
        scroll.verticalScrollElasticity = .none
        addSubview(scroll)
        copyButton = ChipButton(symbol: "tablecells", title: "Copy", tooltip: "Copy as TSV (paste into a spreadsheet)", target: self, action: #selector(copyAll))
        copyButton.isHidden = true
        addSubview(copyButton)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
        NotificationCenter.default.addObserver(self, selector: #selector(columnResized), name: NSTableView.columnDidResizeNotification, object: table)
        apply(context)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    func apply(_ context: BlockContext) {
        self.context = context
        let t = context.theme
        layer?.borderColor = t.border.cgColor
        layer?.backgroundColor = t.background.cgColor
        table.backgroundColor = t.background
        table.gridColor = t.border.withAlphaComponent(0.8)
        for (i, col) in table.tableColumns.enumerated() {
            guard let cell = col.headerCell as? ThemedHeaderCell else { continue }
            cell.fill = t.surface
            cell.separator = t.border
            cell.textColor2 = t.text
            cell.alignmentForText = content.alignments[safe: i] ?? .left
        }
        copyButton.tint = t.secondaryText
        copyButton.hoverFill = t.surfaceStrong
        table.headerView?.needsDisplay = true
        table.reloadData()
    }

    // MARK: Layout

    /// Natural column widths from content, then stretched to fill the available width.
    private func fitColumns(to width: CGFloat) {
        let cols = table.tableColumns
        guard !cols.isEmpty else { return }
        var natural = [CGFloat](repeating: 60, count: cols.count)
        for (i, h) in content.header.enumerated() { natural[i] = max(natural[i], h.size().width + cellPad.width * 2 + 18) }
        for row in rows {
            for (i, cell) in row.enumerated() where i < natural.count {
                natural[i] = max(natural[i], min(cell.size().width + cellPad.width * 2 + 2, 380))
            }
        }
        let total = natural.reduce(0, +)
        let avail = width - 2
        if total < avail {
            let extra = (avail - total) / CGFloat(cols.count)
            natural = natural.map { $0 + extra }
        } else if total > avail {
            // Shrink wide columns toward the available width, but keep them readable.
            let scale = max(0.55, avail / total)
            natural = natural.map { max(80, $0 * scale) }
        }
        for (i, c) in cols.enumerated() { c.width = floor(natural[i]) }
        fitted = true
    }

    private func rowHeight(_ row: Int) -> CGFloat {
        var h: CGFloat = 0
        for (i, col) in table.tableColumns.enumerated() {
            guard let cell = rows[safe: row]?[safe: i], cell.length > 0 else { continue }
            let r = cell.boundingRect(with: CGSize(width: col.width - cellPad.width * 2, height: 10_000), options: [.usesLineFragmentOrigin, .usesFontLeading])
            h = max(h, ceil(r.height))
        }
        return max(h, context.theme.bodyFont.boundingRectForFont.height * 0.9) + cellPad.height * 2
    }

    func height(forWidth width: CGFloat) -> CGFloat {
        if !fitted || abs(width - lastWidth) > 0.5 && !userResized { fitColumns(to: width) }
        lastWidth = width
        let rowsHeight = (0..<rows.count).reduce(CGFloat(0)) { $0 + rowHeight($1) }
        let h = headerHeight + rowsHeight
        table.noteHeightOfRows(withIndexesChanged: IndexSet(integersIn: 0..<rows.count))
        scroll.frame = CGRect(x: 0, y: 0, width: width, height: h + 1)
        let cs = copyButton.intrinsicContentSize
        copyButton.frame = CGRect(x: width - cs.width - 6, y: (headerHeight - cs.height) / 2, width: cs.width, height: cs.height)
        return h + 1
    }

    private var userResized = false

    @objc private func columnResized(_ note: Notification) {
        guard fitted, note.userInfo?["NSOldWidth"] != nil, table.headerView?.resizedColumn ?? -1 >= 0 else { return }
        userResized = true
        onHeightChange?()
    }

    // MARK: Data

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat { rowHeight(row) }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let col = tableColumn, let i = table.tableColumns.firstIndex(of: col) else { return nil }
        let id = NSUserInterfaceItemIdentifier("cell")
        let field = (tableView.makeView(withIdentifier: id, owner: nil) as? CellField) ?? CellField()
        field.identifier = id
        field.pad = cellPad
        let s = NSMutableAttributedString(attributedString: rows[safe: row]?[safe: i] ?? NSAttributedString())
        let p = NSMutableParagraphStyle(); p.alignment = content.alignments[safe: i] ?? .left; p.lineBreakMode = .byWordWrapping
        s.addAttribute(.paragraphStyle, value: p, range: NSRange(location: 0, length: s.length))
        field.text = s
        return field
    }

    func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
        guard let d = tableView.sortDescriptors.first, let key = d.key, let i = Int(key.dropFirst()) else { return }
        rows.sort { a, b in
            let x = a[safe: i]?.string ?? "", y = b[safe: i]?.string ?? ""
            let r = x.localizedStandardCompare(y)
            return d.ascending ? r == .orderedAscending : r == .orderedDescending
        }
        tableView.reloadData()
        onHeightChange?()
    }

    private func tsv(_ selection: IndexSet) -> String {
        let picked = selection.isEmpty ? Array(rows.indices) : Array(selection)
        let clean = { (s: NSAttributedString) in s.string.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces) }
        var out = [content.header.map(clean).joined(separator: "\t")]
        for r in picked { out.append((rows[safe: r] ?? []).map(clean).joined(separator: "\t")) }
        return out.joined(separator: "\n")
    }

    /// Forces every row view to exist, for drawing offscreen.
    func prepareForCapture() {
        table.layoutSubtreeIfNeeded()
        for r in 0..<rows.count {
            for c in 0..<table.numberOfColumns { _ = table.view(atColumn: c, row: r, makeIfNecessary: true) }
        }
    }

    /// Y offsets (in this view) of rows containing `needle`, header included.
    func matchOffsets(_ needle: String) -> [CGFloat] {
        guard !needle.isEmpty else { return [] }
        var out: [CGFloat] = []
        if content.header.contains(where: { $0.string.localizedCaseInsensitiveContains(needle) }) { out.append(0) }
        var y = headerHeight
        for (i, row) in rows.enumerated() {
            if row.contains(where: { $0.string.localizedCaseInsensitiveContains(needle) }) { out.append(y) }
            y += rowHeight(i)
        }
        return out
    }

    @objc private func copyAll() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(tsv(IndexSet()), forType: .string)
        copyButton.flash(title: "Copied")
    }

    override func mouseEntered(with event: NSEvent) { copyButton.isHidden = false }
    override func mouseExited(with event: NSEvent) { copyButton.isHidden = true }
}

/// A table cell that draws wrapped attributed text with padding and inline-code chips.
final class CellField: NSView {
    var text = NSAttributedString() { didSet { needsDisplay = true } }
    var pad = CGSize(width: 12, height: 7)

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: pad.width, dy: pad.height)
        text.draw(with: r, options: [.usesLineFragmentOrigin, .usesFontLeading])
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { i >= 0 && i < count ? self[i] : nil }
}
