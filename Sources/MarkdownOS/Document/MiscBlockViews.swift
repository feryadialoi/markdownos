import AppKit
import SwiftMath

/// Display math, typeset natively with SwiftMath and shown as a crisp image.
@MainActor
final class MathBlockView: NSView, BlockView {
    var onHeightChange: (() -> Void)?
    let sourceText: String
    private let latex: String
    private let imageView = NSImageView()

    init(latex: String, markdown: String, context: BlockContext) {
        self.latex = latex
        self.sourceText = markdown
        super.init(frame: .zero)
        imageView.imageScaling = .scaleNone
        addSubview(imageView)
        apply(context)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    func apply(_ context: BlockContext) {
        imageView.image = Self.render(latex, size: context.theme.bodySize * 1.25, color: context.theme.text, mode: .display)
    }

    func height(forWidth width: CGFloat) -> CGFloat {
        let size = imageView.image?.size ?? CGSize(width: 0, height: 24)
        imageView.frame = CGRect(x: max(0, (width - size.width) / 2), y: 8, width: min(size.width, width), height: size.height)
        return size.height + 16
    }

    /// Typesets LaTeX into an image (2x backing for sharp text). Nil when the LaTeX is invalid.
    static func render(_ latex: String, size: CGFloat, color: NSColor, mode: MTMathUILabelMode) -> NSImage? {
        let label = MTMathUILabel()
        label.latex = latex
        label.fontSize = size
        label.textColor = color
        label.labelMode = mode
        guard label.error == nil else { return nil }
        let fitting = label.fittingSize
        guard fitting.width > 0, fitting.height > 0 else { return nil }
        label.frame = CGRect(origin: .zero, size: fitting)
        label.layout()
        let image = NSImage(size: fitting, flipped: false) { rect in
            label.draw(rect)
            return true
        }
        return image
    }
}

/// Front matter as a compact properties card.
@MainActor
final class FrontMatterView: NSView, BlockView {
    var onHeightChange: (() -> Void)?
    let sourceText: String
    private let pairs: [(String, String)]
    private var keyFields: [NSTextField] = []
    private var valueFields: [NSTextField] = []
    private let rowGap: CGFloat = 6
    private let pad: CGFloat = 14

    init(pairs: [(String, String)], raw: String, context: BlockContext) {
        self.pairs = pairs
        self.sourceText = raw
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.borderWidth = 1
        for (k, v) in pairs {
            let key = NSTextField(labelWithString: k)
            let value = NSTextField(wrappingLabelWithString: v)
            value.isSelectable = true
            keyFields.append(key)
            valueFields.append(value)
            addSubview(key)
            addSubview(value)
        }
        apply(context)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    func apply(_ context: BlockContext) {
        let t = context.theme
        layer?.backgroundColor = t.surface.cgColor
        layer?.borderColor = t.border.cgColor
        for f in keyFields { f.font = t.font(12, .medium); f.textColor = t.secondaryText }
        for f in valueFields { f.font = t.font(13); f.textColor = t.text }
    }

    func height(forWidth width: CGFloat) -> CGFloat {
        let keyWidth = min(160, (keyFields.map { $0.fittingSize.width }.max() ?? 60) + 8)
        var y = pad - 2
        for (k, v) in zip(keyFields, valueFields) {
            v.preferredMaxLayoutWidth = width - keyWidth - pad * 2
            let vh = v.fittingSize.height
            k.frame = CGRect(x: pad, y: y + 1, width: keyWidth, height: k.fittingSize.height)
            v.frame = CGRect(x: pad + keyWidth, y: y, width: width - keyWidth - pad * 2, height: vh)
            y += vh + rowGap
        }
        return y - rowGap + pad - 2
    }
}

/// Wraps a block in a bordered card (same border and radius as diagrams), so a block
/// with no edges of its own, like an embedded OpenAPI spec, shows where it starts and ends.
@MainActor
final class CardBlockView: NSView, BlockView {
    let child: NSView & BlockView
    private let inset: CGFloat = 18
    var onHeightChange: (() -> Void)? {
        didSet { child.onHeightChange = onHeightChange }
    }
    var sourceText: String { child.sourceText }

    init(_ child: NSView & BlockView, context: BlockContext) {
        self.child = child
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.borderWidth = 1
        addSubview(child)
        apply(context)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    func apply(_ context: BlockContext) {
        layer?.borderColor = context.theme.border.cgColor
        layer?.backgroundColor = context.theme.background.cgColor
        child.apply(context)
    }

    func height(forWidth width: CGFloat) -> CGFloat {
        let h = child.height(forWidth: width - inset * 2)
        child.frame = CGRect(x: inset, y: inset, width: width - inset * 2, height: h)
        return h + inset * 2
    }
}
