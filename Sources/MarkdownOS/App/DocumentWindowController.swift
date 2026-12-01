import AppKit
import SwiftUI

private extension NSToolbarItem.Identifier {
    static let back = NSToolbarItem.Identifier("back")
    static let forward = NSToolbarItem.Identifier("forward")
    static let theme = NSToolbarItem.Identifier("theme")
    static let pageWidth = NSToolbarItem.Identifier("pageWidth")
    static let viewMode = NSToolbarItem.Identifier("viewMode")
}

/// One window (or tab): native sidebar on the left, rendered document on the right.
@MainActor
final class DocumentWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate, NSToolbarItemValidation {
    let model: WindowModel
    var onClose: (() -> Void)?
    private weak var viewModeControl: PillSwitch?

    init(root: URL, file: URL?) {
        model = WindowModel(root: root)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1180, height: 820),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.tabbingMode = .preferred
        window.tabbingIdentifier = "MarkdownOS"
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 560, height: 400)
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        super.init(window: window)

        window.contentViewController = SplitController(model: model)
        let toolbar = NSToolbar(identifier: "MarkdownOS.toolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        window.toolbar = toolbar
        window.toolbarStyle = .unified
        window.delegate = self
        window.setContentSize(NSSize(width: 1180, height: 820))
        if !window.setFrameUsingName("MarkdownOS.window") { window.center() }
        window.setFrameAutosaveName("MarkdownOS.window")

        model.window = window
        applyChrome()
        model.document.onThemeApplied = { [weak self] in self?.applyChrome() }
        if let file { model.open(file) } else { model.showEmpty() }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: Window

    func windowWillClose(_ notification: Notification) {
        model.stop()
        onClose?()
    }


    // MARK: Actions

    @objc func goBack(_ sender: Any?) { model.goBack() }
    @objc func goForward(_ sender: Any?) { model.goForward() }
    @objc func reloadDocument(_ sender: Any?) { model.reload() }
    @objc func showFiles(_ sender: Any?) { model.sidebarMode = .files; revealSidebar() }
    @objc func showOutline(_ sender: Any?) { model.sidebarMode = .outline; revealSidebar() }

    @objc func showFind(_ sender: Any?) { model.document.showFindBar() }

    @objc func toggleSource(_ sender: Any?) {
        model.document.showSource.toggle()
        viewModeControl?.select(model.document.showSource ? 1 : 0)
    }

    /// Window background and toolbar controls follow the document theme, so the title
    /// bar, sidebar and page read as one surface.
    private func applyChrome() {
        guard let window else { return }
        let t = ThemeStore.resolved(for: window.contentView)
        window.backgroundColor = t.background
        viewModeControl?.apply(t)
        viewModeControl?.select(model.document.showSource ? 1 : 0)
        model.objectWillChange.send()
    }
    @objc func printDocument(_ sender: Any?) { model.document.printDocument() }
    @objc func exportPDF(_ sender: Any?) { model.document.exportPDF() }

    @objc func revealInFinder(_ sender: Any?) {
        NSWorkspace.shared.activateFileViewerSelecting([model.currentFile ?? model.root])
    }

    @objc func copyFilePath(_ sender: Any?) {
        guard let path = model.currentFile?.path else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(path, forType: .string)
    }

    private func revealSidebar() {
        guard let split = window?.contentViewController as? NSSplitViewController,
              let item = split.splitViewItems.first, item.isCollapsed else { return }
        item.animator().isCollapsed = false
    }

    func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
        switch item.itemIdentifier {
        case .back: return model.canGoBack
        case .forward: return model.canGoForward
        default: return true
        }
    }

    @objc func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(goBack(_:)): return model.canGoBack
        case #selector(goForward(_:)): return model.canGoForward
        case #selector(reloadDocument(_:)), #selector(copyFilePath(_:)), #selector(printDocument(_:)), #selector(exportPDF(_:)): return model.currentFile != nil
        case #selector(toggleSource(_:)):
            item.state = model.document.showSource ? .on : .off
            return model.currentFile != nil
        case #selector(showFiles(_:)):
            item.state = model.sidebarMode == .files ? .on : .off
        case #selector(showOutline(_:)):
            item.state = model.sidebarMode == .outline ? .on : .off
        default: break
        }
        return true
    }

    // MARK: Toolbar

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.toggleSidebar, .sidebarTrackingSeparator, .back, .forward, .flexibleSpace, .viewMode, .pageWidth, .theme]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        switch id {
        case .back:
            return navItem(id, "chevron.backward", "Back", #selector(goBack(_:)))
        case .forward:
            return navItem(id, "chevron.forward", "Forward", #selector(goForward(_:)))
        case .viewMode:
            let control = PillSwitch(titles: ["Preview", "Source"], tooltips: ["Rendered document", "Markdown source (⌥⌘U)"], theme: ThemeStore.resolved())
            control.select(model.document.showSource ? 1 : 0)
            control.onChange = { [weak self] i in self?.model.document.showSource = i == 1 }
            viewModeControl = control
            let item = NSToolbarItem(itemIdentifier: id)
            item.view = control
            item.label = "View"
            return item
        case .pageWidth:
            let item = NSToolbarItem(itemIdentifier: id)
            item.image = Chrome.icon("arrow.left.and.right", "Page width")
            item.label = "Page Width"
            item.toolTip = "Centered or full width page (⌃⌘[ / ⌃⌘])"
            item.action = #selector(AppDelegate.togglePageWidth(_:))
            item.isBordered = false
            return item
        case .theme:
            let item = NSMenuToolbarItem(itemIdentifier: id)
            item.image = Chrome.icon("circle.lefthalf.filled", "Theme")
            item.label = "Theme"
            item.toolTip = "Theme"
            item.showsIndicator = false
            let menu = NSMenu()
            for preset in Theme.all {
                let m = NSMenuItem(title: preset.name, action: #selector(AppDelegate.setThemePreset(_:)), keyEquivalent: "")
                m.representedObject = preset.id
                menu.addItem(m)
            }
            menu.addItem(.separator())
            for (title, raw) in [("System Appearance", "system"), ("Light", "light"), ("Dark", "dark")] {
                let m = NSMenuItem(title: title, action: #selector(AppDelegate.setTheme(_:)), keyEquivalent: "")
                m.representedObject = raw
                menu.addItem(m)
            }
            menu.addItem(.separator())
            menu.addItem(NSMenuItem(title: "Settings…", action: #selector(AppDelegate.showSettings(_:)), keyEquivalent: ""))
            item.menu = menu
            return item
        default:
            return nil
        }
    }

    private func navItem(_ id: NSToolbarItem.Identifier, _ symbol: String, _ label: String, _ action: Selector) -> NSToolbarItem {
        let item = NSToolbarItem(itemIdentifier: id)
        item.image = Chrome.icon(symbol, label, size: 13)
        item.label = label
        item.toolTip = label
        item.action = action
        item.target = self
        item.isBordered = false
        item.isNavigational = true
        item.autovalidates = true
        return item
    }
}

/// Sidebar (SwiftUI list) plus the document view.
@MainActor
final class SplitController: NSSplitViewController {
    init(model: WindowModel) {
        super.init(nibName: nil, bundle: nil)
        let sidebarHost = NSHostingController(rootView: SidebarView(model: model))
        sidebarHost.sizingOptions = []
        let sidebar = NSSplitViewItem(sidebarWithViewController: sidebarHost)
        sidebar.minimumThickness = 200
        sidebar.maximumThickness = 460
        sidebar.canCollapse = true
        let detail = NSSplitViewItem(viewController: model.document)
        detail.minimumThickness = 360
        addSplitViewItem(sidebar)
        addSplitViewItem(detail)
        splitView.autosaveName = "MarkdownOS.split"
    }

    required init?(coder: NSCoder) { fatalError("not used") }
}
