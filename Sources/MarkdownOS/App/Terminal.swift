import AppKit
import Darwin

/// Terminal mode: an interactive full-screen viewer drawn with the kitty graphics protocol
/// (kitty, Ghostty, WezTerm, Konsole, Rex). It renders only the visible part of the
/// document with the same native views as the desktop app and redraws as you scroll.
///
///   MarkdownOS --kitty <file> [--theme id] [--dark|--light] [--centered] [--source] [--print]
///
/// `--print` (or a non-terminal stdout) writes the whole document once instead.
@MainActor
enum Terminal {
    static func run(_ args: [String]) -> Int32 {
        guard let input = args.first(where: { !$0.hasPrefix("--") && !isOptionValue($0, in: args) }) else {
            FileHandle.standardError.write("usage: mdos --term <file> [--theme id] [--dark|--light] [--centered] [--source]\n".data(using: .utf8)!)
            return 2
        }
        let path = (input as NSString).expandingTildeInPath
        guard FileManager.default.fileExists(atPath: path) else {
            FileHandle.standardError.write("mdos: no such file: \(input)\n".data(using: .utf8)!)
            return 1
        }
        let dark = args.contains("--dark") ? true : args.contains("--light") ? false : CLI.systemIsDark
        let theme = CLI.option(args, "--theme").flatMap(Theme.named) ?? Theme.named(Prefs.themeID) ?? .graphite
        let fullWidth = !args.contains("--centered")
        let source = args.contains("--source")
        if args.contains("--print") || isatty(STDOUT_FILENO) == 0 || isatty(STDIN_FILENO) == 0 {
            return printOnce(path, theme: theme, dark: dark, fullWidth: fullWidth, source: source)
        }
        let viewer = TerminalViewer(path: path, theme: theme, dark: dark, fullWidth: fullWidth, source: source)
        return viewer.run()
    }

    private static func isOptionValue(_ s: String, in args: [String]) -> Bool {
        guard let i = args.firstIndex(of: s), i > 0 else { return false }
        return ["--theme", "--width"].contains(args[i - 1])
    }

    /// Non-interactive output for pipes and scripts: the whole document, top to bottom.
    private static func printOnce(_ path: String, theme: Theme, dark: Bool, fullWidth: Bool, source: Bool) -> Int32 {
        let size = TerminalViewer.terminalSize()
        let scale = TerminalViewer.pixelsPerPoint(cells: size.cells, pixels: size.pixels)
        guard let rep = CLI.renderDocument(path, width: max(360, size.pixels.width / scale), theme: theme, dark: dark, fullWidth: fullWidth, source: source, scale: scale),
              let png = rep.representation(using: .png, properties: [:]) else { return 1 }
        TerminalOut.write(Kitty.image(png, id: 1, columns: Int(size.cells.width), rows: nil, cursorStays: false))
        TerminalOut.write("\n")
        return 0
    }
}

/// Writes to the terminal with plain POSIX write: a lost connection (laptop sleep, a Rex
/// client reconnecting) returns an error here instead of crashing the process.
enum TerminalOut {
    nonisolated(unsafe) static var broken = false

    static func write(_ data: Data) {
        guard !data.isEmpty else { return }
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            guard var p = raw.baseAddress else { return }
            var left = raw.count
            var stalls = 0
            while left > 0 {
                let n = Darwin.write(STDOUT_FILENO, p, left)
                if n > 0 {
                    p += n
                    left -= n
                    stalls = 0
                    continue
                }
                if n < 0 && (errno == EINTR) { continue }
                if n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK) && stalls < 50 {
                    stalls += 1
                    var fds = pollfd(fd: STDOUT_FILENO, events: Int16(POLLOUT), revents: 0)
                    _ = poll(&fds, 1, 100)
                    continue
                }
                broken = true
                return
            }
            broken = false
        }
    }

    static func write(_ s: String) { write(Data(s.utf8)) }
}

/// Kitty graphics protocol escapes.
enum Kitty {
    /// Transmit and display a PNG in 4096-byte base64 chunks. `q=2` silences replies,
    /// `c`/`r` scale it to a cell box, `C=1` keeps the cursor where it was.
    static func image(_ png: Data, id: UInt32, columns: Int, rows: Int?, cursorStays: Bool) -> Data {
        let b64 = png.base64EncodedString()
        var out = ""
        var index = b64.startIndex
        var first = true
        while index < b64.endIndex {
            let end = b64.index(index, offsetBy: 4096, limitedBy: b64.endIndex) ?? b64.endIndex
            let more = end < b64.endIndex ? 1 : 0
            var control = "m=\(more)"
            if first {
                control = "a=T,f=100,i=\(id),q=2"
                if columns > 0 { control += ",c=\(columns)" }
                if let rows { control += ",r=\(rows)" }
                if cursorStays { control += ",C=1" }
                control += ",m=\(more)"
            }
            out += "\u{1B}_G\(control);\(b64[index..<end])\u{1B}\\"
            index = end
            first = false
        }
        return out.data(using: .utf8)!
    }

    static func delete(id: UInt32) -> String { "\u{1B}_Ga=d,d=I,i=\(id),q=2\u{1B}\\" }

    /// Transmits a PNG without displaying it. Locally it goes through a temporary file the
    /// terminal reads and deletes (no image bytes through the pty); over SSH it is sent inline.
    static func transmit(_ png: Data, id: UInt32, viaFile: Bool) -> Data {
        if viaFile {
            let path = "/tmp/mdos-tty-graphics-protocol-\(getpid())-\(id).png"
            if (try? png.write(to: URL(fileURLWithPath: path))) != nil {
                let b64 = Data(path.utf8).base64EncodedString()
                return "\u{1B}_Ga=t,f=100,t=t,i=\(id),q=2;\(b64)\u{1B}\\".data(using: .utf8)!
            }
        }
        let b64 = png.base64EncodedString()
        var out = ""
        var index = b64.startIndex
        var first = true
        while index < b64.endIndex {
            let end = b64.index(index, offsetBy: 4096, limitedBy: b64.endIndex) ?? b64.endIndex
            let more = end < b64.endIndex ? 1 : 0
            out += "\u{1B}_G\(first ? "a=t,f=100,i=\(id),q=2," : "")m=\(more);\(b64[index..<end])\u{1B}\\"
            index = end
            first = false
        }
        return out.data(using: .utf8)!
    }

    /// A virtual placement: the image is shown wherever its Unicode placeholder cells are.
    static func virtualPlacement(id: UInt32, columns: Int) -> String {
        "\u{1B}_Ga=p,U=1,i=\(id),c=\(columns),r=1,q=2\u{1B}\\"
    }

    /// One row of placeholder cells for image `id` (the id rides in the 24-bit foreground
    /// color). The first cell names row 0 and column 0; the rest continue left to right.
    static func placeholderRow(id: UInt32, columns: Int) -> String {
        let color = "\u{1B}[38;2;\((id >> 16) & 255);\((id >> 8) & 255);\(id & 255)m"
        let placeholder = "\u{10EEEE}"
        return color + placeholder + "\u{0305}\u{0305}" + String(repeating: placeholder, count: max(0, columns - 1))
    }
    static let deleteAll = "\u{1B}_Ga=d,d=A,q=2\u{1B}\\"
}

nonisolated(unsafe) private var terminalResized: sig_atomic_t = 0
nonisolated(unsafe) private var terminalQuit: sig_atomic_t = 0

@MainActor
final class TerminalViewer {
    private enum Mode { case document, outline(Int), search(String), diagram }

    /// Full-screen diagram view: the vector scene redrawn at any zoom.
    private struct DiagramView {
        var scene: Scene
        var source: String
        var scale: CGFloat = 1
        var origin = CGPoint.zero   // scene point shown at the viewport's top-left
    }

    private var path: String
    private let controller = DocumentController()
    private var theme: Theme
    private var dark: Bool
    private var mode: Mode = .document
    private var cells = CGSize(width: 80, height: 24)
    private var pixels = CGSize(width: 1280, height: 768)
    private var scrollY: CGFloat = 0
    private var imageID: UInt32 = 1
    /// Any redraw that is not a pure scroll means the page content changed: tiles are redrawn.
    private var needsDraw = true {
        didSet { if needsDraw && !scrollOnly { tilesDirty = true } }
    }
    private var modified: Date?
    private var query = ""
    private var matches: [CGFloat] = []
    private var matchIndex = 0
    private var message: String?
    private var original = termios()

    private var units: [DocumentController.Unit] = []
    private var focus: Int?
    private var selection: (view: NSView, range: NSRange)?
    private var drag: (start: CGPoint, cell: CGPoint, hit: (NSView, Int)?, moved: Bool)?
    private var diagramView: DiagramView?
    private var history: [(String, CGFloat)] = []
    /// Page tiles already stored in the terminal: tile index -> image id.
    private var tiles: [Int: UInt32] = [:]
    private var nextTileID: UInt32 = 100
    private var tilesDirty = true
    private var scrollOnly = false
    private let transmitViaFile: Bool = {
        let env = ProcessInfo.processInfo.environment
        if let mode = env["MDOS_KITTY_TRANSFER"] { return mode == "file" }
        return env["SSH_CONNECTION"] == nil && env["SSH_TTY"] == nil
    }()
    /// Invisible window hosting the document, so its controls get real mouse events.
    private var host: NSWindow?

    init(path: String, theme: Theme, dark: Bool, fullWidth: Bool, source: Bool) {
        self.path = path
        self.theme = theme
        self.dark = dark
        controller.themeOverride = theme
        controller.fullWidthOverride = fullWidth
        controller.showSource = source
        controller.onOpenLocal = { [weak self] url, anchor in self?.openLocal(url, anchor: anchor) }
    }

    // MARK: Geometry

    static func terminalSize() -> (cells: CGSize, pixels: CGSize) {
        var w = winsize()
        for fd in [STDOUT_FILENO, STDIN_FILENO, STDERR_FILENO] where ioctl(fd, TIOCGWINSZ, &w) == 0 && w.ws_col > 0 {
            let cols = CGFloat(w.ws_col), rows = CGFloat(w.ws_row)
            let px = w.ws_xpixel > 0 ? CGFloat(w.ws_xpixel) : cols * 16
            let py = w.ws_ypixel > 0 ? CGFloat(w.ws_ypixel) : rows * 32
            return (CGSize(width: cols, height: rows), CGSize(width: px, height: py))
        }
        return (CGSize(width: 100, height: 40), CGSize(width: 1600, height: 1280))
    }

    /// Terminal pixels per page point, chosen so one line of body text is about one
    /// terminal row tall, whatever the screen's pixel density (1x or Retina).
    static func pixelsPerPoint(cells: CGSize, pixels: CGSize) -> CGFloat {
        let cellPx = pixels.height / max(cells.height, 1)
        return max(0.6, min(3, cellPx / 20))
    }

    private var pxPerPt: CGFloat { Self.pixelsPerPoint(cells: cells, pixels: pixels) }
    private var cellHeightPt: CGFloat { pixels.height / max(cells.height, 1) / pxPerPt }
    private var cellWidthPt: CGFloat { pixels.width / max(cells.width, 1) / pxPerPt }
    private var viewportRows: Int { max(1, Int(cells.height) - 1) }
    /// Visible document area in points (the bitmap is 2x, one pixel per terminal pixel).
    private var viewport: CGSize { CGSize(width: pixels.width / pxPerPt, height: CGFloat(viewportRows) * cellHeightPt) }
    private var docHeight: CGFloat { max(controller.contentHeight, viewport.height) }
    private var maxScroll: CGFloat { max(0, docHeight - viewport.height) }

    /// A terminal cell (1-based) to a point in the viewport, in points.
    private func viewportPoint(col: Int, row: Int) -> CGPoint {
        CGPoint(x: (CGFloat(col) - 0.5) * cellWidthPt, y: (CGFloat(row) - 0.5) * cellHeightPt)
    }

    // MARK: Lifecycle

    func run() -> Int32 {
        let size = Self.terminalSize()
        cells = size.cells
        pixels = size.pixels
        if let log = ProcessInfo.processInfo.environment["MDOS_DEBUG_LOG"] {
            debugLog("start cells=\(cells) pixels=\(pixels) viewport=\(viewport) cellPt=\(cellHeightPt)", to: log)
        }
        controller.view.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: viewport), styleMask: [.borderless],
                              backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = controller.view
        host = window
        layoutController()
        guard load() else { return 1 }
        enterTerminal()
        defer { leaveTerminal() }
        signal(SIGWINCH) { _ in terminalResized = 1 }
        // Hang-up (terminal closed) or termination: leave the screen clean instead of dying
        // with the terminal still in mouse and full-screen mode.
        signal(SIGHUP) { _ in terminalQuit = 1 }
        signal(SIGTERM) { _ in terminalQuit = 1 }
        signal(SIGPIPE, SIG_IGN)

        var buffer: [UInt8] = []
        var lastCheck = Date()
        var lastTurn = Date()
        var brokenTurns = 0
        while true {
            if terminalQuit != 0 { return 0 }
            brokenTurns = TerminalOut.broken ? brokenTurns + 1 : 0
            if brokenTurns > 100 { return 1 }   // terminal unreachable for good
            // A long gap between loop turns means the Mac slept or the terminal reconnected:
            // restore the terminal modes and send the page again.
            if Date().timeIntervalSince(lastTurn) > 3 || TerminalOut.broken {
                restoreModes()
                tilesDirty = true
                needsDraw = true
            }
            lastTurn = Date()
            if terminalResized != 0 {
                terminalResized = 0
                let s = Self.terminalSize()
                if s.cells != cells || s.pixels != pixels {
                    cells = s.cells
                    pixels = s.pixels
                    out("\u{1B}[2J")
                    layoutController()
                    refreshUnits()
                    if diagramView != nil { fitDiagram() }
                    needsDraw = true
                }
            }
            if Date().timeIntervalSince(lastCheck) > 0.4 {
                lastCheck = Date()
                reloadIfChanged()
            }
            if needsDraw { draw(); needsDraw = false }

            var fds = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
            guard poll(&fds, 1, 120) > 0 else {
                // A lone Esc with nothing after it is the Esc key, not the start of a sequence.
                if buffer == [27] { buffer = []; if !handle(.escape) { return 0 } }
                prefetchTiles()
                continue
            }
            if fds.revents & Int16(POLLHUP) != 0 { return 0 }
            var chunk = [UInt8](repeating: 0, count: 512)
            let n = read(STDIN_FILENO, &chunk, chunk.count)
            if n <= 0 { continue }
            buffer += chunk[0..<n]
            while !buffer.isEmpty {
                guard let (key, used) = Self.parseKey(buffer) else { break }
                buffer.removeFirst(used)
                if !handle(key) { return 0 }
            }
        }
    }

    private func layoutController() {
        host?.setContentSize(viewport)
        controller.view.frame = CGRect(origin: .zero, size: viewport)
        controller.view.layoutSubtreeIfNeeded()
        scrollY = min(scrollY, maxScroll)
    }

    @discardableResult
    private func load() -> Bool {
        guard let data = FileManager.default.contents(atPath: path) else { return false }
        modified = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
        controller.show(text: String(decoding: data, as: UTF8.self), fileURL: URL(fileURLWithPath: path).standardizedFileURL)
        controller.view.layoutSubtreeIfNeeded()
        scrollY = min(scrollY, maxScroll)
        selection = nil
        refreshUnits()
        needsDraw = true
        return true
    }

    private func refreshUnits() {
        units = controller.units()
        if let f = focus, f >= units.count { focus = units.isEmpty ? nil : units.count - 1 }
    }

    private func reloadIfChanged() {
        let m = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
        if m != modified { load(); refreshSearch() }
    }

    private func openLocal(_ url: URL, anchor: String?) {
        let target = url.standardizedFileURL.path
        guard FileManager.default.fileExists(atPath: target) else { message = "not found: \(url.lastPathComponent) "; return }
        guard FileNode.isViewable(url) else { NSWorkspace.shared.open(url); return }
        history.append((path, scrollY))
        path = target
        scrollY = 0
        focus = nil
        query = ""
        matches = []
        load()
        if let anchor, let y = controller.headingY(MarkdownRenderer.slug(anchor)) ?? controller.headingY(anchor) {
            scrollY = max(0, min(y - cellHeightPt, maxScroll))
        }
        out("\u{1B}[2J")
        needsDraw = true
    }

    private func goBack() {
        guard let (p, y) = history.popLast() else { message = "no history "; return }
        path = p
        focus = nil
        load()
        scrollY = min(y, maxScroll)
        out("\u{1B}[2J")
        needsDraw = true
    }

    private func enterTerminal() {
        tcgetattr(STDIN_FILENO, &original)
        var raw = original
        raw.c_lflag &= ~tcflag_t(ECHO | ICANON | ISIG | IEXTEN)
        raw.c_iflag &= ~tcflag_t(IXON | ICRNL)
        tcsetattr(STDIN_FILENO, TCSAFLUSH, &raw)
        // Alternate screen, hidden cursor, SGR mouse with button-motion tracking (for drags).
        out("\u{1B}[?1049h\u{1B}[?25l\u{1B}[?7l\u{1B}[?1002h\u{1B}[?1006h\u{1B}[2J")
    }

    /// Re-sends the screen and input modes (alternate screen, no cursor, no wrap, mouse).
    private func restoreModes() {
        out("\u{1B}[?1049h\u{1B}[?25l\u{1B}[?7l\u{1B}[?1002h\u{1B}[?1006h\u{1B}[2J")
    }

    private func leaveTerminal() {
        out(Kitty.deleteAll + "\u{1B}[?1006l\u{1B}[?1002l\u{1B}[?7h\u{1B}[?25h\u{1B}[?1049l")
        tcsetattr(STDIN_FILENO, TCSAFLUSH, &original)
    }

    private func out(_ s: String) {
        if let log = ProcessInfo.processInfo.environment["MDOS_DEBUG_LOG"], s.contains("a=p") || s.contains("a=t") {
            debugLog(String(s.replacingOccurrences(of: "\u{1B}", with: "^[").prefix(400)), to: log)
        }
        TerminalOut.write(s)
    }

    private func debugLog(_ line: String, to path: String) {
        let text = line + "\n"
        if let h = FileHandle(forWritingAtPath: path) { h.seekToEndOfFile(); h.write(text.data(using: .utf8)!); try? h.close() }
        else { try? text.write(toFile: path, atomically: false, encoding: .utf8) }
    }

    /// Copies to the system clipboard, and through OSC 52 so it also works over SSH.
    private func copy(_ text: String, what: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        out("\u{1B}]52;c;\(Data(text.utf8).base64EncodedString())\u{7}")
        message = "copied \(what) "
        needsDraw = true
    }

    // MARK: Drawing

    private func draw() {
        switch mode {
        case .document, .search: drawDocument()
        case .outline(let selected): drawOutline(selected)
        case .diagram: drawDiagram()
        }
        drawStatus()
    }

    private func bitmap(_ size: CGSize) -> NSBitmapImageRep? {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int((size.width * pxPerPt).rounded()), pixelsHigh: Int((size.height * pxPerPt).rounded()),
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        rep?.size = size
        return rep
    }

    private func send(_ rep: NSBitmapImageRep) {
        guard let png = rep.representation(using: .png, properties: [:]) else { return }
        // MDOS_FRAME_DUMP=/path.png saves each frame, for debugging without a screen.
        if let dump = ProcessInfo.processInfo.environment["MDOS_FRAME_DUMP"] {
            try? png.write(to: URL(fileURLWithPath: dump))
        }
        // Draw the new frame, then remove the old one, so redraws never flash empty.
        let old = imageID
        imageID = imageID == 1 ? 2 : 1
        out("\u{1B}[H")
        TerminalOut.write(Kitty.image(png, id: imageID, columns: Int(cells.width), rows: viewportRows, cursorStays: true))
        out(Kitty.delete(id: old))
    }

    /// Rendering happens a screen at a time; the result is sliced into one-row strips.
    private var chunkHeight: CGFloat { CGFloat(viewportRows) * cellHeightPt }
    private var cellHeightPx: Int { Int((cellHeightPt * pxPerPt).rounded()) }

    /// MDOS_KITTY_MODE=frames sends one full image per redraw instead of stored strips.
    private let framesMode = ProcessInfo.processInfo.environment["MDOS_KITTY_MODE"] == "frames"

    private func drawDocument() {
        if framesMode { return drawFrame() }
        // Old strips stay on screen until the new rows are written, so a redraw never flashes empty.
        let retired = tilesDirty ? retireTiles() : []
        // Scroll by whole text rows: every screen row shows exactly one stored strip.
        scrollY = max(0, min((scrollY / cellHeightPt).rounded() * cellHeightPt, maxScroll))
        let topRow = Int((scrollY / cellHeightPt).rounded())
        let cols = Int(cells.width)
        // Each row is written as Unicode placeholder cells that reference a stored strip,
        // so the terminal places the image in its own cell grid; scrolling only rewrites text.
        var commands = "\u{1B}[H"
        for r in 0..<viewportRows {
            commands += "\u{1B}[\(r + 1);1H"
            if let id = stripID(topRow + r) {
                commands += Kitty.placeholderRow(id: id, columns: cols)
            } else {
                commands += "\u{1B}[0m\u{1B}[K"
            }
        }
        commands += "\u{1B}[0m"
        for id in retired { commands += Kitty.delete(id: id) }
        out(commands)
    }

    /// One full image of the visible area, sent fresh on every redraw.
    private func drawFrame() {
        scrollY = max(0, min(scrollY, maxScroll))
        let area = CGRect(x: 0, y: scrollY, width: viewport.width, height: viewport.height)
        guard let rep = bitmap(area.size) else { return }
        controller.prepareCapture(area)
        controller.documentView.cacheDisplay(in: area, to: rep)
        drawFocusRing(in: rep, area: area)
        send(rep)
    }

    /// Draws the focused block's ring into a rendered area (bitmap coordinates are y-up).
    private func drawFocusRing(in rep: NSBitmapImageRep, area: CGRect) {
        guard let f = focus, let unit = units[safe: f], unit.rect.intersects(area) else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let r = unit.rect.insetBy(dx: -4, dy: -3)
        let local = CGRect(x: r.minX, y: area.height - (r.maxY - area.minY), width: r.width, height: r.height)
        let path = NSBezierPath(roundedRect: local, xRadius: 8, yRadius: 8)
        resolved.accent.withAlphaComponent(0.07).setFill()
        path.fill()
        resolved.accent.setStroke()
        path.lineWidth = 1.5
        path.stroke()
        NSGraphicsContext.restoreGraphicsState()
    }

    /// Stored image id for one document row, rendering its screen-sized chunk if needed.
    private func stripID(_ row: Int) -> UInt32? {
        if let id = tiles[row] { return id }
        let rowsPerChunk = viewportRows
        let chunk = row / rowsPerChunk
        let rect = CGRect(x: 0, y: CGFloat(chunk * rowsPerChunk) * cellHeightPt, width: viewport.width, height: chunkHeight)
        guard rect.minY < docHeight, let rep = bitmap(rect.size) else { return nil }
        controller.prepareCapture(rect)
        controller.documentView.cacheDisplay(in: rect, to: rep)
        drawFocusRing(in: rep, area: rect)
        guard let image = rep.cgImage else { return nil }
        if let dump = ProcessInfo.processInfo.environment["MDOS_FRAME_DUMP"],
           let png = rep.representation(using: .png, properties: [:]) { try? png.write(to: URL(fileURLWithPath: dump)) }
        var payload = Data()
        for i in 0..<rowsPerChunk {
            let y = i * cellHeightPx
            guard y < image.height, let strip = image.cropping(to: CGRect(x: 0, y: y, width: image.width, height: min(cellHeightPx, image.height - y))),
                  let png = NSBitmapImageRep(cgImage: strip).representation(using: .png, properties: [:]) else { continue }
            let id = nextTileID
            nextTileID += 1
            payload += Kitty.transmit(png, id: id, viaFile: transmitViaFile)
            payload += Kitty.virtualPlacement(id: id, columns: Int(cells.width)).data(using: .utf8)!
            tiles[chunk * rowsPerChunk + i] = id
        }
        TerminalOut.write(payload)
        return tiles[row]
    }

    /// Forgets every stored strip so the next rows render fresh; returns the old ids,
    /// which the caller deletes once the new rows are on screen.
    private func retireTiles() -> [UInt32] {
        let old = Array(tiles.values)
        tiles = [:]
        tilesDirty = false
        return old
    }

    /// While idle, render the screens just above and below so scrolling stays instant.
    private func prefetchTiles() {
        guard case .document = mode, !tilesDirty else { return }
        let topRow = Int((scrollY / cellHeightPt).rounded())
        for row in [topRow + viewportRows, topRow + viewportRows * 2, topRow - 1] where row >= 0 && tiles[row] == nil
            && CGFloat(row) * cellHeightPt < docHeight {
            _ = stripID(row)
            return
        }
    }

    private func drawDiagram() {
        guard let d = diagramView, let rep = bitmap(viewport) else { return }
        NSGraphicsContext.saveGraphicsState()
        let gc = NSGraphicsContext(bitmapImageRep: rep)!
        NSGraphicsContext.current = gc
        let ctx = gc.cgContext
        ctx.setFillColor(resolved.background.cgColor)
        ctx.fill(CGRect(origin: .zero, size: viewport))
        ctx.translateBy(x: 0, y: viewport.height)
        ctx.scaleBy(x: d.scale, y: -d.scale)
        ctx.translateBy(x: -d.origin.x, y: -d.origin.y)
        SceneRenderer.draw(d.scene, in: ctx)
        NSGraphicsContext.restoreGraphicsState()
        send(rep)
    }

    private func drawOutline(_ selected: Int) {
        let t = resolved
        let items = controller.outlineItems
        out(Kitty.deleteAll + "\u{1B}[H\u{1B}[2J")
        tiles = [:]
        let fg = ansi(t.text), dim = ansi(t.tertiaryText), sec = ansi(t.secondaryText), sel = ansiBG(t.surfaceStrong), acc = ansi(t.accent)
        out("\u{1B}[1;3H\(dim)OUTLINE\u{1B}[0m")
        guard !items.isEmpty else { out("\u{1B}[3;3H\(sec)No headings\u{1B}[0m"); return }
        let minLevel = items.map(\.level).min() ?? 1
        let visible = viewportRows - 3
        let start = max(0, min(selected - visible / 2, items.count - visible))
        for (row, i) in (start..<min(items.count, start + visible)).enumerated() {
            let item = items[i]
            let indent = String(repeating: "  ", count: item.level - minLevel)
            var line = indent + item.text
            let width = Int(cells.width) - 6
            if line.count > width { line = String(line.prefix(width - 1)) + "…" }
            let isSel = i == selected
            let color = isSel ? fg : (item.level - minLevel >= 2 ? dim : sec)
            let marker = isSel ? "\(acc)▍\u{1B}[0m" : " "
            let pad = String(repeating: " ", count: max(0, width - line.count))
            out("\u{1B}[\(row + 3);2H\(marker)\(isSel ? sel : "")\(color) \(line)\(pad)\u{1B}[0m")
        }
    }

    private func drawStatus() {
        let t = resolved
        let row = Int(cells.height)
        let name = (path as NSString).lastPathComponent
        let percent = maxScroll > 0 ? Int((scrollY / maxScroll * 100).rounded()) : 100
        var left: String
        var right: String
        switch mode {
        case .document:
            let view = controller.showSource ? "Source" : "Preview"
            let found = query.isEmpty ? "" : (matches.isEmpty ? "  no match: \(query)" : "  \(matchIndex + 1)/\(matches.count): \(query)")
            let focused = focus.map { "  block \($0 + 1)/\(units.count)" } ?? ""
            left = " \(name)  \(percent)%  \(view)\(focused)\(found)"
            right = message ?? (focus != nil
                ? "y copy  enter open  [ ] blocks  esc clear "
                : "j/k scroll  +/- text size  [ ] blocks  drag select  click open  z diagram  o outline  / find  s source  t theme  q quit ")
        case .outline:
            left = " \(name)  Outline"
            right = "j/k move  enter jump  esc back "
        case .search(let text):
            left = " /\(text)▏"
            right = "enter find  esc cancel "
        case .diagram:
            let zoom = Int(((diagramView?.scale ?? 1) * 100).rounded())
            left = " \(name)  Diagram  \(zoom)%"
            right = message ?? "+/- or wheel zoom  drag or hjkl pan  0 fit  y source  c image  esc back "
        }
        // One cell short of the edge: writing the last cell can make a terminal scroll.
        let width = Int(cells.width) - 1
        if left.count + right.count > width { right = "" }
        if left.count > width { left = String(left.prefix(width)) }
        let gap = String(repeating: " ", count: max(0, width - left.count - right.count))
        out("\u{1B}[\(row);1H\(ansiBG(t.surface))\(ansi(t.secondaryText))\(left)\(gap)\(ansi(t.tertiaryText))\(right)\u{1B}[0m")
        message = nil
    }

    private var resolved: ResolvedTheme { theme.resolved(dark: dark) }

    private func ansi(_ c: NSColor) -> String {
        let s = c.usingColorSpace(.sRGB) ?? c
        return "\u{1B}[38;2;\(Int(s.redComponent * 255));\(Int(s.greenComponent * 255));\(Int(s.blueComponent * 255))m"
    }

    private func ansiBG(_ c: NSColor) -> String {
        let s = c.usingColorSpace(.sRGB) ?? c
        return "\u{1B}[48;2;\(Int(s.redComponent * 255));\(Int(s.greenComponent * 255));\(Int(s.blueComponent * 255))m"
    }

    // MARK: Input

    enum Key: Equatable {
        case char(Character), up, down, left, right, pageUp, pageDown, home, end, enter, escape, backspace, tab
        case wheelUp(Int, Int), wheelDown(Int, Int), ctrl(Character), ignored
        /// Left button: press, drag motion, release, at a 1-based cell.
        case press(Int, Int), motion(Int, Int), release(Int, Int)
    }

    /// Parses one key from the front of the buffer; nil when a sequence is incomplete.
    static func parseKey(_ b: [UInt8]) -> (Key, Int)? {
        guard let first = b.first else { return nil }
        if first == 27 {
            if b.count == 1 { return nil }
            guard b[1] == 91 || b[1] == 79 else { return (.escape, 1) }
            guard b.count >= 3 else { return nil }
            if b[2] == 60 { // SGR mouse: ESC [ < btn ; col ; row M|m
                guard let end = b.firstIndex(where: { $0 == 77 || $0 == 109 }) else { return nil }
                let parts = String(decoding: b[3..<end], as: UTF8.self).split(separator: ";").compactMap { Int($0) }
                guard parts.count == 3 else { return (.ignored, end + 1) }
                let (button, col, row) = (parts[0], parts[1], parts[2])
                let released = b[end] == 109
                switch button {
                case 64: return (.wheelUp(col, row), end + 1)
                case 65: return (.wheelDown(col, row), end + 1)
                case 0: return (released ? .release(col, row) : .press(col, row), end + 1)
                case 32: return (.motion(col, row), end + 1)
                default: return (released && button & 3 == 0 ? .release(col, row) : .ignored, end + 1)
                }
            }
            switch b[2] {
            case 65: return (.up, 3)
            case 66: return (.down, 3)
            case 67: return (.right, 3)
            case 68: return (.left, 3)
            case 72: return (.home, 3)
            case 70: return (.end, 3)
            default: break
            }
            if let tilde = b[2...].firstIndex(of: 126) {
                let code = String(decoding: b[2..<tilde], as: UTF8.self)
                let key: Key = ["5": .pageUp, "6": .pageDown, "1": .home, "4": .end, "7": .home, "8": .end][code] ?? .ignored
                return (key, tilde + 1)
            }
            if b[2] >= 64 && b[2] <= 126 { return (.ignored, 3) }
            return b.count > 8 ? (.ignored, b.count) : nil
        }
        switch first {
        case 13, 10: return (.enter, 1)
        case 127, 8: return (.backspace, 1)
        case 9: return (.tab, 1)
        case 1...26: return (.ctrl(Character(UnicodeScalar(first + 96))), 1)
        default: break
        }
        let len = first < 0x80 ? 1 : first < 0xE0 ? 2 : first < 0xF0 ? 3 : 4
        guard b.count >= len else { return nil }
        let s = String(decoding: b[0..<len], as: UTF8.self)
        return (s.first.map { .char($0) } ?? .ignored, len)
    }

    /// Returns false to quit.
    private func handle(_ key: Key) -> Bool {
        switch mode {
        case .document: return handleDocument(key)
        case .outline(let selected): handleOutline(key, selected); return true
        case .search(let text): handleSearch(key, text); return true
        case .diagram: handleDiagram(key); return true
        }
    }

    private func scroll(by dy: CGFloat) {
        let target = max(0, min(scrollY + dy, maxScroll))
        guard target != scrollY else { return }
        scrollY = target
        scrollOnly = true
        needsDraw = true
        scrollOnly = false
    }

    private func docPoint(col: Int, row: Int) -> CGPoint {
        let p = viewportPoint(col: col, row: row)
        return CGPoint(x: p.x, y: p.y + scrollY)
    }

    private func setFocus(_ i: Int?) {
        clearSelection()
        focus = i
        if let i, let u = units[safe: i] {
            if u.rect.minY < scrollY + cellHeightPt { scrollY = max(0, u.rect.minY - cellHeightPt * 2) }
            else if u.rect.maxY > scrollY + viewport.height - cellHeightPt {
                scrollY = min(maxScroll, max(u.rect.minY - cellHeightPt * 2, u.rect.maxY - viewport.height + cellHeightPt * 2))
            }
        }
        needsDraw = true
    }

    private func clearSelection() {
        guard selection != nil else { return }
        selection = nil
        controller.select(nil, nil)
        refreshSearch()
        needsDraw = true
    }

    private func handleDocument(_ key: Key) -> Bool {
        let line = cellHeightPt * 3
        let page = viewport.height - cellHeightPt * 2
        switch key {
        case .char("q"), .ctrl("c"): return false
        case .char("j"), .down: scroll(by: line)
        case .char("k"), .up: scroll(by: -line)
        case .wheelDown: scroll(by: line)
        case .wheelUp: scroll(by: -line)
        case .char(" "), .char("f"), .pageDown, .ctrl("f"): scroll(by: page)
        case .char("b"), .pageUp, .ctrl("b"): scroll(by: -page)
        case .char("d"), .ctrl("d"): scroll(by: page / 2)
        case .char("u"), .ctrl("u"): scroll(by: -page / 2)
        case .char("g"), .home: scroll(by: -scrollY)
        case .char("G"), .end: scroll(by: maxScroll - scrollY)

        // Page zoom (text size), like Cmd = and Cmd - in the app.
        case .char("+"), .char("="): zoomPage(to: (controller.scaleOverride ?? CGFloat(Prefs.zoom)) + 0.1)
        case .char("-"), .char("_"): zoomPage(to: (controller.scaleOverride ?? CGFloat(Prefs.zoom)) - 0.1)
        case .char("0"): zoomPage(to: 1)

        // Blocks
        case .char("]"), .char("J"):
            let next = focus.map { $0 + 1 } ?? (units.firstIndex { $0.rect.maxY > scrollY } ?? 0)
            setFocus(min(next, max(0, units.count - 1)))
        case .char("["), .char("K"):
            let prev = focus.map { $0 - 1 } ?? (units.lastIndex { $0.rect.minY < scrollY + viewport.height } ?? 0)
            setFocus(max(0, prev))
        case .char("y"):
            if let s = selection {
                let text = controller.text(in: s.view, s.range)
                copy(text, what: "\(text.count) characters")
            } else if let f = focus, let u = units[safe: f] {
                copy(u.markdown, what: "block as Markdown")
            } else {
                message = "focus a block ([ or ]) or drag to select first "
            }
        case .char("Y"):
            if let text = String(data: FileManager.default.contents(atPath: path) ?? Data(), encoding: .utf8) {
                copy(text, what: "whole document")
            }
        case .enter, .char("z"):
            if let f = focus, let diagram = units[safe: f]?.view as? DiagramBlockView { openDiagram(diagram) }
            else if case .char("z") = key {
                if let d = firstVisibleDiagram() { openDiagram(d) } else { message = "no diagram on screen "; needsDraw = true }
            }
        case .char("o"), .tab:
            let items = controller.outlineItems
            let current = items.lastIndex { (controller.headingY($0.id) ?? 0) <= scrollY + 4 } ?? 0
            mode = .outline(current)
            needsDraw = true
        case .char("/"):
            mode = .search("")
            needsDraw = true
        case .char("n"): jumpMatch(1)
        case .char("N"): jumpMatch(-1)
        case .char("s"):
            controller.showSource.toggle()
            afterRebuild()
        case .char("w"):
            controller.fullWidthOverride = !(controller.fullWidthOverride ?? true)
            rebuild(message: controller.fullWidthOverride == true ? "full width" : "centered")
        case .char("t"):
            let all = Theme.all
            let i = ((all.firstIndex { $0.id == theme.id } ?? 0) + 1) % all.count
            theme = all[i]
            controller.themeOverride = theme
            rebuild(message: "theme: \(theme.name)")
        case .char("m"):
            dark.toggle()
            controller.view.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            rebuild(message: dark ? "dark" : "light")
        case .char("r"), .ctrl("l"):
            load()
            refreshSearch()
            out("\u{1B}[2J")
            needsDraw = true
        case .backspace, .char("H"):
            goBack()
        case .escape:
            if selection != nil { clearSelection() }
            else if focus != nil { focus = nil; needsDraw = true }
            else if !query.isEmpty { query = ""; matches = []; controller.highlightMatches("", currentY: nil); needsDraw = true }

        // Mouse
        case .press(let col, let row):
            let p = docPoint(col: col, row: row)
            drag = (p, CGPoint(x: col, y: row), controller.textHit(p), false)
        case .motion(let col, let row):
            guard var d = drag else { break }
            if !d.moved && abs(CGFloat(col) - d.cell.x) + abs(CGFloat(row) - d.cell.y) < 1 { break }
            d.moved = true
            drag = d
            // Auto-scroll when dragging past the top or bottom edge.
            if row >= viewportRows { scroll(by: cellHeightPt * 2) } else if row <= 1 { scroll(by: -cellHeightPt * 2) }
            if let (view, start) = d.hit, let (v2, end) = controller.textHit(docPoint(col: col, row: row)), v2 === view {
                let r = NSRange(location: min(start, end), length: abs(end - start))
                selection = (view, r)
                controller.select(view, r)
                focus = nil
                needsDraw = true
            }
        case .release(let col, let row):
            guard let d = drag else { break }
            drag = nil
            if d.moved {
                if let s = selection, s.range.length > 0 {
                    copy(controller.text(in: s.view, s.range), what: "\(s.range.length) characters")
                }
                break
            }
            clearSelection()
            let p = docPoint(col: col, row: row)
            if forwardClick(at: p) {
                refreshUnits()
                needsDraw = true
            } else if let link = controller.link(at: p) {
                controller.followLink(link)
                needsDraw = true
            } else if let diagram = controller.diagram(at: p) {
                openDiagram(diagram)
            } else if let i = units.firstIndex(where: { $0.rect.contains(p) }) {
                setFocus(i == focus ? nil : i)
            } else if focus != nil {
                focus = nil
                needsDraw = true
            }
        default: break
        }
        return true
    }

    /// Delivers a click to a control inside a block (OpenAPI rows, Expand All, curl, Copy,
    /// wrap). Text, tables and diagrams are left to the terminal's own handling.
    private func forwardClick(at docPoint: CGPoint) -> Bool {
        let doc = controller.documentView
        guard let window = host, let content = window.contentView else { return false }
        controller.prepareCapture(CGRect(x: 0, y: scrollY, width: viewport.width, height: viewport.height))
        let windowPoint = doc.convert(docPoint, to: nil)
        guard let hit = content.hitTest(content.superview?.convert(windowPoint, from: nil) ?? windowPoint) else { return false }
        var chain: [NSView] = []
        var v: NSView? = hit
        while let cur = v, cur !== doc { chain.append(cur); v = cur.superview }
        if chain.contains(where: { $0 is NSTextView || $0 is NSTableView || $0 is NSTableHeaderView || $0 is DiagramScrollView || $0 is DiagramToolbar }) {
            return false
        }
        if let control = chain.first(where: { $0 is NSControl }) as? NSControl {
            control.performClick(nil)
            return true
        }
        let blockRoots: [AnyClass] = [RichTextBlockView.self, CardBlockView.self, OpenAPIBlockView.self, CodeBlockView.self,
                                      TableBlockView.self, MathBlockView.self, FrontMatterView.self, DiagramBlockView.self]
        guard let target = chain.first, !blockRoots.contains(where: { target.isKind(of: $0) }) else { return false }
        func event(_ type: NSEvent.EventType) -> NSEvent? {
            NSEvent.mouseEvent(with: type, location: windowPoint, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
        }
        guard let down = event(.leftMouseDown), let up = event(.leftMouseUp) else { return false }
        target.mouseDown(with: down)
        target.mouseUp(with: up)
        controller.view.layoutSubtreeIfNeeded()
        return true
    }

    private func firstVisibleDiagram() -> DiagramBlockView? {
        units.first { $0.view is DiagramBlockView && $0.rect.maxY > scrollY && $0.rect.minY < scrollY + viewport.height }?.view as? DiagramBlockView
    }

    private func afterRebuild() {
        controller.view.layoutSubtreeIfNeeded()
        refreshUnits()
        refreshSearch()
        scrollY = min(scrollY, maxScroll)
        needsDraw = true
    }

    /// Changes the document's text size, keeping the reading position (as a fraction).
    private func zoomPage(to value: CGFloat) {
        let scale = max(0.4, min(2.5, (value * 10).rounded() / 10))
        guard scale != (controller.scaleOverride ?? CGFloat(Prefs.zoom)) else { return }
        let fraction = maxScroll > 0 ? scrollY / maxScroll : 0
        controller.scaleOverride = scale
        controller.reapplyTheme()
        afterRebuild()
        scrollY = (maxScroll * fraction).rounded()
        message = "text \(Int((scale * 100).rounded()))% "
    }

    private func rebuild(message: String) {
        controller.reapplyTheme()
        afterRebuild()
        self.message = message + " "
    }

    // MARK: Diagram mode

    private func openDiagram(_ block: DiagramBlockView) {
        guard let scene = block.scene else { message = "this diagram has an error; see its code "; needsDraw = true; return }
        diagramView = DiagramView(scene: scene, source: block.source)
        fitDiagram()
        mode = .diagram
        out("\u{1B}[2J")
        needsDraw = true
    }

    private func fitDiagram() {
        guard var d = diagramView else { return }
        let pad: CGFloat = 24
        d.scale = max(0.05, min((viewport.width - pad * 2) / max(d.scene.size.width, 1), (viewport.height - pad * 2) / max(d.scene.size.height, 1), 4))
        d.origin = CGPoint(x: d.scene.size.width / 2 - viewport.width / 2 / d.scale,
                           y: d.scene.size.height / 2 - viewport.height / 2 / d.scale)
        diagramView = d
    }

    /// Zooms keeping the scene point under `anchor` (viewport points) still.
    private func zoom(_ factor: CGFloat, at anchor: CGPoint? = nil) {
        guard var d = diagramView else { return }
        let a = anchor ?? CGPoint(x: viewport.width / 2, y: viewport.height / 2)
        let scenePoint = CGPoint(x: d.origin.x + a.x / d.scale, y: d.origin.y + a.y / d.scale)
        d.scale = max(0.05, min(d.scale * factor, 16))
        d.origin = CGPoint(x: scenePoint.x - a.x / d.scale, y: scenePoint.y - a.y / d.scale)
        diagramView = d
        needsDraw = true
    }

    private func pan(dx: CGFloat, dy: CGFloat) {
        guard var d = diagramView else { return }
        d.origin.x += dx / d.scale
        d.origin.y += dy / d.scale
        diagramView = d
        needsDraw = true
    }

    private func handleDiagram(_ key: Key) {
        let step = min(viewport.width, viewport.height) * 0.12
        switch key {
        case .char("+"), .char("="): zoom(1.25)
        case .char("-"), .char("_"): zoom(0.8)
        case .char("0"): fitDiagram(); needsDraw = true
        case .wheelUp(let c, let r): zoom(1.15, at: viewportPoint(col: c, row: r))
        case .wheelDown(let c, let r): zoom(1 / 1.15, at: viewportPoint(col: c, row: r))
        case .char("h"), .left: pan(dx: -step, dy: 0)
        case .char("l"), .right: pan(dx: step, dy: 0)
        case .char("k"), .up: pan(dx: 0, dy: -step)
        case .char("j"), .down: pan(dx: 0, dy: step)
        case .press(let c, let r):
            drag = (viewportPoint(col: c, row: r), CGPoint(x: c, y: r), nil, false)
        case .motion(let c, let r):
            guard var d = drag else { break }
            let p = viewportPoint(col: c, row: r)
            pan(dx: d.start.x - p.x, dy: d.start.y - p.y)
            d.start = p
            d.moved = true
            drag = d
        case .release:
            drag = nil
        case .char("y"):
            if let d = diagramView { copy(d.source, what: "diagram source") }
        case .char("c"):
            if let d = diagramView, let png = SceneRenderer.png(d.scene, scale: 2) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setData(png, forType: .png)
                if let pdf = SceneRenderer.pdf(d.scene) { NSPasteboard.general.setData(pdf, forType: .pdf) }
                message = "copied diagram image "
                needsDraw = true
            }
        case .escape, .char("q"), .backspace:
            mode = .document
            diagramView = nil
            drag = nil
            out(Kitty.delete(id: 1) + Kitty.delete(id: 2) + "\u{1B}[2J")
            needsDraw = true
        default: break
        }
    }

    // MARK: Outline and search

    private func handleOutline(_ key: Key, _ selected: Int) {
        let count = controller.outlineItems.count
        switch key {
        case .char("j"), .down, .wheelDown: mode = .outline(min(max(0, count - 1), selected + 1))
        case .char("k"), .up, .wheelUp: mode = .outline(max(0, selected - 1))
        case .char("g"), .home: mode = .outline(0)
        case .char("G"), .end: mode = .outline(max(0, count - 1))
        case .enter:
            if let item = controller.outlineItems[safe: selected], let y = controller.headingY(item.id) {
                scrollY = max(0, min(y - cellHeightPt, maxScroll))
            }
            mode = .document
            out("\u{1B}[2J")
        case .escape, .char("o"), .char("q"), .tab:
            mode = .document
            out("\u{1B}[2J")
        default: break
        }
        needsDraw = true
    }

    private func handleSearch(_ key: Key, _ text: String) {
        switch key {
        case .enter:
            query = text
            mode = .document
            refreshSearch()
            if let first = matches.firstIndex(where: { $0 >= scrollY }) ?? (matches.isEmpty ? nil : 0) {
                matchIndex = first
                jumpMatch(0)
            }
        case .escape, .ctrl("c"):
            mode = .document
        case .backspace:
            mode = .search(String(text.dropLast()))
        case .char(let c):
            mode = .search(text + String(c))
        default: break
        }
        needsDraw = true
    }

    private func refreshSearch() {
        matches = controller.matchOffsets(query)
        matchIndex = min(matchIndex, max(0, matches.count - 1))
        controller.highlightMatches(query, currentY: matches[safe: matchIndex])
    }

    private func jumpMatch(_ step: Int) {
        guard !matches.isEmpty else { return }
        matchIndex = (matchIndex + step + matches.count) % matches.count
        let y = matches[matchIndex]
        controller.highlightMatches(query, currentY: y)
        if y < scrollY + cellHeightPt || y > scrollY + viewport.height - cellHeightPt * 3 {
            scrollY = max(0, min(y - viewport.height / 3, maxScroll))
        }
        needsDraw = true
    }
}
