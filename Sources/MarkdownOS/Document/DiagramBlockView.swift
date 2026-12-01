import AppKit

/// Draws a Scene at its natural size. Zoom comes from the enclosing scroll view's magnification.
final class SceneView: NSView {
    var scene: Scene { didSet { frame.size = scene.size; needsDisplay = true } }

    init(scene: Scene) {
        self.scene = scene
        super.init(frame: CGRect(origin: .zero, size: scene.size))
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        SceneRenderer.draw(scene, in: ctx)
    }
}

/// Keeps a smaller document centered in the viewport.
final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposed: NSRect) -> NSRect {
        var r = super.constrainBoundsRect(proposed)
        guard let doc = documentView else { return r }
        if r.width > doc.frame.width { r.origin.x = (doc.frame.width - r.width) / 2 }
        if r.height > doc.frame.height { r.origin.y = (doc.frame.height - r.height) / 2 }
        return r
    }
}

/// Scroll view for diagrams: pinch and ⌘-scroll zoom, drag to pan, double-click to fit.
/// Inline, plain vertical scrolling passes through to the document.
final class DiagramScrollView: NSScrollView {
    var inline = true
    var fitScale: CGFloat = 1
    var onDoubleClick: (() -> Void)?
    private var dragStart: (CGPoint, CGPoint)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        contentView = CenteringClipView()
        allowsMagnification = true
        minMagnification = 0.05
        maxMagnification = 10
        drawsBackground = false
        hasHorizontalScroller = true
        hasVerticalScroller = true
        autohidesScrollers = true
        scrollerStyle = .overlay
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    var isZoomed: Bool { abs(magnification - fitScale) > 0.01 }

    override func scrollWheel(with event: NSEvent) {
        if event.modifierFlags.contains(.command) {
            let factor = exp(event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.01 : 0.08))
            let p = contentView.convert(event.locationInWindow, from: nil)
            setMagnification(min(maxMagnification, max(minMagnification, magnification * factor)), centeredAt: p)
            return
        }
        if inline && !isZoomed {
            nextResponder?.scrollWheel(with: event)
            return
        }
        super.scrollWheel(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { onDoubleClick?(); return }
        dragStart = (event.locationInWindow, contentView.bounds.origin)
        NSCursor.closedHand.push()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let (start, origin) = dragStart else { return }
        let dx = (event.locationInWindow.x - start.x) / magnification
        let dy = (event.locationInWindow.y - start.y) / magnification
        contentView.scroll(to: CGPoint(x: origin.x - dx, y: origin.y + dy))
        reflectScrolledClipView(contentView)
    }

    override func mouseUp(with event: NSEvent) {
        if dragStart != nil { NSCursor.pop() }
        dragStart = nil
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }

    func fit(animated: Bool = false) {
        guard let doc = documentView else { return }
        let target = fitScale
        let center = CGPoint(x: doc.frame.midX, y: doc.frame.midY)
        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.2
                animator().setMagnification(target, centeredAt: center)
            }
        } else {
            setMagnification(target, centeredAt: center)
        }
    }

    func computeFit(padding: CGFloat, maxScale: CGFloat) {
        guard let doc = documentView, doc.frame.width > 0 else { return }
        let w = bounds.width - padding * 2, h = bounds.height - padding * 2
        fitScale = max(minMagnification, min(maxScale, w / doc.frame.width, h / doc.frame.height))
    }
}

/// Floating toolbar shared by inline diagrams and the full-screen window.
final class DiagramToolbar: NSView {
    private(set) var buttons: [ChipButton] = []
    let zoomLabel = NSTextField(labelWithString: "100%")

    init(target: AnyObject, fullScreen: Bool) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 9
        layer?.borderWidth = 1
        func b(_ s: String, _ tip: String, _ a: String) -> ChipButton {
            ChipButton(symbol: s, tooltip: tip, target: target, action: NSSelectorFromString(a))
        }
        buttons = [
            b("minus.magnifyingglass", "Zoom out", "zoomOut"),
            b("plus.magnifyingglass", "Zoom in", "zoomIn"),
            b("arrow.up.left.and.down.right.magnifyingglass", "Fit (double-click)", "fitDiagram"),
            b("photo", "Copy as image", "copyImage"),
            b("chevron.left.forwardslash.chevron.right", "Copy source", "copySource"),
        ]
        if !fullScreen { buttons.append(b("curlybraces", "Show code", "showCode")) }
        buttons.append(fullScreen ? b("xmark", "Close (Esc)", "closeFullScreen") : b("arrow.up.left.and.arrow.down.right", "Full screen", "openFullScreen"))
        zoomLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        zoomLabel.alignment = .center
        addSubview(zoomLabel)
        buttons.forEach(addSubview)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func style(_ t: ResolvedTheme) {
        layer?.backgroundColor = t.background.withAlphaComponent(0.92).cgColor
        layer?.borderColor = t.border.cgColor
        zoomLabel.textColor = t.secondaryText
        for b in buttons { b.tint = t.secondaryText; b.hoverFill = t.surfaceStrong }
    }

    var preferredSize: CGSize { CGSize(width: CGFloat(buttons.count) * 26 + 46 + 12, height: 30) }

    override func layout() {
        super.layout()
        var x: CGFloat = 4
        for (i, b) in buttons.enumerated() {
            if i == 2 {
                zoomLabel.frame = CGRect(x: x, y: 7, width: 44, height: 16)
                x += 46
            }
            b.frame = CGRect(x: x, y: 4, width: 24, height: 22)
            x += 26
            if i == 2 { x += 4 }
        }
    }
}

@MainActor
final class DiagramBlockView: NSView, BlockView {
    var onHeightChange: (() -> Void)?
    let sourceText: String
    let language: String
    let source: String
    private var context: BlockContext
    private(set) var scene: Scene?
    private var errorView: NSView?
    private let scroll = DiagramScrollView()
    private var sceneView: SceneView?
    private var toolbar: DiagramToolbar!
    private var magnificationObserver: NSObjectProtocol?
    private var codeView: CodeBlockView?
    private var showingCode = false
    private let maxInlineHeight: CGFloat = 640

    init(language: String, source: String, markdown: String, context: BlockContext) {
        self.language = language
        self.source = source
        self.sourceText = markdown
        self.context = context
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.borderWidth = 1
        layer?.masksToBounds = true
        toolbar = DiagramToolbar(target: self, fullScreen: false)
        toolbar.alphaValue = 0
        scroll.onDoubleClick = { [weak self] in self?.scroll.fit(animated: true) }
        magnificationObserver = NotificationCenter.default.addObserver(
            forName: NSScrollView.didEndLiveMagnifyNotification, object: scroll, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateZoomLabel() }
        }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
        build()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    deinit {
        if let magnificationObserver { NotificationCenter.default.removeObserver(magnificationObserver) }
    }

    override var isFlipped: Bool { true }

    private func build() {
        subviews.forEach { $0.removeFromSuperview() }
        errorView = nil
        codeView = nil
        let t = context.theme
        layer?.borderColor = t.border.cgColor
        layer?.backgroundColor = t.background.cgColor
        toolbar.style(t)
        if showingCode {
            let code = CodeBlockView(language: language, code: source, markdown: sourceText, context: context)
            code.accessory = ChipButton(symbol: "point.3.connected.trianglepath.dotted", title: "Diagram", tooltip: "Show diagram", target: self, action: #selector(showDiagram))
            code.onHeightChange = { [weak self] in self?.onHeightChange?() }
            codeView = code
            layer?.borderWidth = 0
            layer?.backgroundColor = nil
            addSubview(code)
            return
        }
        do {
            let s = try Diagrams.scene(source: source, language: language, theme: t)
            scene = s
            if let sceneView { sceneView.scene = s } else { sceneView = SceneView(scene: s) }
            scroll.documentView = sceneView
            addSubview(scroll)
            addSubview(toolbar)
        } catch {
            scene = nil
            let v = DiagramErrorView(message: error.localizedDescription, source: source, language: language, context: context)
            errorView = v
            layer?.borderWidth = 0
            layer?.backgroundColor = nil
            addSubview(v)
        }
        if scene != nil { layer?.borderWidth = 1 }
    }

    func apply(_ context: BlockContext) {
        let wasZoomed = scroll.isZoomed
        let mag = scroll.magnification
        self.context = context
        build()
        if wasZoomed { scroll.magnification = mag }
    }

    func height(forWidth width: CGFloat) -> CGFloat {
        if let codeView {
            let h = codeView.height(forWidth: width)
            codeView.frame = CGRect(x: 0, y: 0, width: width, height: h)
            return h
        }
        if let errorView = errorView as? DiagramErrorView {
            let h = errorView.height(forWidth: width)
            errorView.frame = CGRect(x: 0, y: 0, width: width, height: h)
            return h
        }
        guard let scene else { return 80 }
        let pad: CGFloat = 20
        let fit = min(1, (width - pad * 2) / max(scene.size.width, 1))
        var h = scene.size.height * fit + pad * 2
        h = max(110, min(h, maxInlineHeight))
        let wasZoomed = scroll.isZoomed
        scroll.frame = CGRect(x: 0, y: 0, width: width, height: h)
        scroll.computeFit(padding: pad, maxScale: 1)
        if !wasZoomed { scroll.fit() }
        let ts = toolbar.preferredSize
        toolbar.frame = CGRect(x: width - ts.width - 10, y: 10, width: ts.width, height: ts.height)
        updateZoomLabel()
        return h
    }

    private func updateZoomLabel() {
        toolbar.zoomLabel.stringValue = "\(Int((scroll.magnification * 100).rounded()))%"
    }

    override func mouseEntered(with event: NSEvent) {
        NSAnimationContext.runAnimationGroup { $0.duration = 0.15; toolbar.animator().alphaValue = 1 }
    }

    override func mouseExited(with event: NSEvent) {
        NSAnimationContext.runAnimationGroup { $0.duration = 0.2; toolbar.animator().alphaValue = 0 }
    }

    // MARK: Actions

    @objc func zoomIn() { zoom(1.25) }
    @objc func zoomOut() { zoom(0.8) }
    @objc func fitDiagram() { scroll.fit(animated: true); updateZoomLabel() }

    private func zoom(_ f: CGFloat) {
        let center = scroll.contentView.bounds
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            scroll.animator().setMagnification(scroll.magnification * f, centeredAt: CGPoint(x: center.midX, y: center.midY))
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in self?.updateZoomLabel() }
    }

    @objc func copyImage() {
        guard let scene else { return }
        DiagramBlockView.copyToPasteboard(scene)
        toolbar.buttons[3].flash()
    }

    @objc func copySource() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(source, forType: .string)
        toolbar.buttons[4].flash()
    }

    @objc func showCode() {
        showingCode = true
        build()
        onHeightChange?()
    }

    @objc func showDiagram() {
        showingCode = false
        build()
        onHeightChange?()
    }

    @objc func openFullScreen() {
        guard let scene else { return }
        DiagramWindowController.show(scene: scene, source: source, theme: context.theme, from: window)
    }

    static func copyToPasteboard(_ scene: Scene) {
        let pb = NSPasteboard.general
        pb.clearContents()
        if let png = SceneRenderer.png(scene, scale: 2) { pb.setData(png, forType: .png) }
        if let pdf = SceneRenderer.pdf(scene) { pb.setData(pdf, forType: .pdf) }
    }
}

/// Shown instead of a diagram that cannot render: a short note and the source.
@MainActor
final class DiagramErrorView: NSView {
    private let note = NSTextField(wrappingLabelWithString: "")
    private let icon = NSImageView()
    private let code: CodeBlockView

    init(message: String, source: String, language: String, context: BlockContext) {
        code = CodeBlockView(language: language, code: source, markdown: source, context: context)
        super.init(frame: .zero)
        let t = context.theme
        icon.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .medium).applying(.init(paletteColors: [t.warning])))
        note.stringValue = message
        note.font = t.font(12.5)
        note.textColor = t.secondaryText
        addSubview(icon)
        addSubview(note)
        addSubview(code)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    func height(forWidth width: CGFloat) -> CGFloat {
        icon.frame = CGRect(x: 2, y: 2, width: 16, height: 16)
        note.preferredMaxLayoutWidth = width - 26
        let nh = note.fittingSize.height
        note.frame = CGRect(x: 24, y: 1, width: width - 26, height: nh)
        let top = max(20, nh) + 8
        let ch = code.height(forWidth: width)
        code.frame = CGRect(x: 0, y: top, width: width, height: ch)
        return top + ch
    }
}

/// Full-screen diagram viewer: its own window, entered into macOS full screen.
@MainActor
final class DiagramWindowController: NSWindowController, NSWindowDelegate {
    private static var open: [DiagramWindowController] = []
    private let scroll = DiagramScrollView()
    private var toolbar: DiagramToolbar!
    private let scene: Scene
    private let source: String

    static func show(scene: Scene, source: String, theme: ResolvedTheme, from parent: NSWindow?) {
        let c = DiagramWindowController(scene: scene, source: source, theme: theme, frame: parent?.frame ?? NSScreen.main?.frame ?? .zero)
        open.append(c)
        c.showWindow(nil)
        c.window?.toggleFullScreen(nil)
    }

    private init(scene: Scene, source: String, theme: ResolvedTheme, frame: CGRect) {
        self.scene = scene
        self.source = source
        let w = KeyWindow(contentRect: frame, styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.backgroundColor = theme.background
        w.collectionBehavior = [.fullScreenPrimary]
        w.isReleasedWhenClosed = false
        super.init(window: w)
        w.delegate = self
        let content = NSView(frame: CGRect(origin: .zero, size: frame.size))
        content.wantsLayer = true
        content.layer?.backgroundColor = theme.background.cgColor
        scroll.inline = false
        scroll.frame = content.bounds
        scroll.autoresizingMask = [.width, .height]
        scroll.documentView = SceneView(scene: scene)
        scroll.onDoubleClick = { [weak self] in self?.fitDiagram() }
        content.addSubview(scroll)
        toolbar = DiagramToolbar(target: self, fullScreen: true)
        toolbar.style(theme)
        let ts = toolbar.preferredSize
        toolbar.frame = CGRect(x: frame.width - ts.width - 18, y: frame.height - ts.height - 18, width: ts.width, height: ts.height)
        toolbar.autoresizingMask = [.minXMargin, .minYMargin]
        content.addSubview(toolbar)
        w.contentView = content
        w.onCancel = { [weak self] in self?.closeFullScreen() }
        DispatchQueue.main.async { [weak self] in self?.fitDiagram() }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func windowDidResize(_ notification: Notification) { fitDiagram() }

    func windowWillClose(_ notification: Notification) {
        DiagramWindowController.open.removeAll { $0 === self }
    }

    func windowDidExitFullScreen(_ notification: Notification) { window?.close() }

    @objc func zoomIn() { zoom(1.25) }
    @objc func zoomOut() { zoom(0.8) }
    @objc func fitDiagram() {
        scroll.computeFit(padding: 48, maxScale: 4)
        scroll.fit(animated: true)
        updateLabel()
    }
    @objc func copyImage() { DiagramBlockView.copyToPasteboard(scene); toolbar.buttons[3].flash() }
    @objc func copySource() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(source, forType: .string)
        toolbar.buttons[4].flash()
    }
    @objc func closeFullScreen() {
        guard let window else { return }
        if window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil) } else { window.close() }
    }

    private func zoom(_ f: CGFloat) {
        let c = scroll.contentView.bounds
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            scroll.animator().setMagnification(scroll.magnification * f, centeredAt: CGPoint(x: c.midX, y: c.midY))
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in self?.updateLabel() }
    }

    private func updateLabel() {
        toolbar.zoomLabel.stringValue = "\(Int((scroll.magnification * 100).rounded()))%"
    }
}

/// Window that turns Esc into a close request and handles zoom keys.
final class KeyWindow: NSWindow {
    var onCancel: (() -> Void)?
    override func cancelOperation(_ sender: Any?) { onCancel?() }
    override var canBecomeKey: Bool { true }
}
