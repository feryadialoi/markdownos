import AppKit

/// Everything a block needs from the document it sits in.
struct BlockContext {
    var theme: ResolvedTheme
    /// Folder of the Markdown file, for resolving relative paths (images, `openapi file=`).
    var baseURL: URL?
}

/// A view that renders one block of a document (code, table, diagram, OpenAPI, math).
/// The document stacks these vertically and asks each for its height at a given width.
@MainActor
protocol BlockView: NSView {
    /// Lays the view out for `width` and returns the height it needs. The document then
    /// sets the frame to (width, height).
    func height(forWidth width: CGFloat) -> CGFloat
    /// Set by the document. Call it when the block's height changes on its own
    /// (a section expanded or collapsed).
    var onHeightChange: (() -> Void)? { get set }
    /// Re-color and re-measure for a new theme, appearance or font scale.
    func apply(_ context: BlockContext)
    /// Markdown source of the block, used by the block copy button.
    var sourceText: String { get }
}
