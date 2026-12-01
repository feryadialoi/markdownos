import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation, NSMenuDelegate {
    private(set) var controllers: [DocumentWindowController] = []
    private let recentMenu = NSMenu(title: "Open Recent")

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = true
        recentMenu.delegate = self
        NSApp.mainMenu = MainMenu.make(recentMenu: recentMenu)
        applyTheme()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if controllers.isEmpty { restoreSession() }
        if controllers.isEmpty { showOpenPanel() }
        NSApp.activate(ignoringOtherApps: true)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        urls.forEach { open($0) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag && controllers.isEmpty { showOpenPanel() }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) { saveSession() }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    // MARK: Opening

    func open(_ input: URL) {
        let url = input.standardizedFileURL.resolvingSymlinksInPath()
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else {
            NSSound.beep()
            return
        }
        if !isDir.boolValue, let existing = controllers.first(where: { $0.model.currentFile == url }) {
            existing.window?.makeKeyAndOrderFront(nil)
            return
        }
        let root = isDir.boolValue ? url : url.deletingLastPathComponent()
        let file = isDir.boolValue ? Self.defaultFile(in: url) : url
        openWindow(root: root, file: file)
        Prefs.addRecent(url)
        NSDocumentController.shared.noteNewRecentDocumentURL(url)
    }

    private func openWindow(root: URL, file: URL?) {
        let controller = DocumentWindowController(root: root, file: file)
        controller.onClose = { [weak self, weak controller] in
            self?.controllers.removeAll { $0 === controller }
        }
        controllers.append(controller)
        controller.showWindow(nil)
    }

    static func defaultFile(in dir: URL) -> URL? {
        for name in ["README.md", "Readme.md", "readme.md", "index.md", "INDEX.md"] {
            let candidate = dir.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
        }
        return FileNode.children(of: dir).first { !$0.isDirectory }?.url
    }

    @objc func openDocument(_ sender: Any?) { showOpenPanel() }

    private func showOpenPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.message = "Open a Markdown, OpenAPI or YAML/JSON file, or a folder"
        if panel.runModal() == .OK { panel.urls.forEach { open($0) } }
    }

    @objc private func openRecent(_ sender: NSMenuItem) {
        if let url = sender.representedObject as? URL { open(url) }
    }

    @objc private func clearRecent(_ sender: Any?) {
        Prefs.recent = []
        NSDocumentController.shared.clearRecentDocuments(nil)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === recentMenu else { return }
        menu.removeAllItems()
        for path in Prefs.recent {
            let url = URL(fileURLWithPath: path)
            let parent = url.deletingLastPathComponent().lastPathComponent
            let item = NSMenuItem(title: "\(url.lastPathComponent)  (\(parent))", action: #selector(openRecent(_:)), keyEquivalent: "")
            item.representedObject = url
            item.target = self
            item.toolTip = path
            let icon = NSWorkspace.shared.icon(forFile: path)
            icon.size = NSSize(width: 16, height: 16)
            item.image = icon
            menu.addItem(item)
        }
        if !Prefs.recent.isEmpty { menu.addItem(.separator()) }
        let clear = NSMenuItem(title: "Clear Menu", action: #selector(clearRecent(_:)), keyEquivalent: "")
        clear.target = self
        clear.isEnabled = !Prefs.recent.isEmpty
        menu.addItem(clear)
    }

    // MARK: Session

    private func saveSession() {
        Prefs.session = controllers.map { c in
            var entry = ["root": c.model.root.path]
            if let file = c.model.currentFile { entry["file"] = file.path }
            return entry
        }
    }

    private func restoreSession() {
        for entry in Prefs.session {
            guard let root = entry["root"], FileManager.default.fileExists(atPath: root) else { continue }
            let file = entry["file"].flatMap { FileManager.default.fileExists(atPath: $0) ? URL(fileURLWithPath: $0) : nil }
            openWindow(root: URL(fileURLWithPath: root), file: file)
        }
    }

    // MARK: Appearance and options

    @objc func setTheme(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let mode = ThemeMode(rawValue: raw) else { return }
        Prefs.theme = mode
        applyTheme()
    }

    func applyTheme() {
        switch Prefs.theme {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    @objc func setThemePreset(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        ThemeStore.select(id)
    }

    @objc func showSettings(_ sender: Any?) {
        SettingsWindowController.shared.present()
    }

    @objc func mdZoomIn(_ sender: Any?) { setZoom(Prefs.zoom + 0.1) }
    @objc func mdZoomOut(_ sender: Any?) { setZoom(Prefs.zoom - 0.1) }
    @objc func mdActualSize(_ sender: Any?) { setZoom(1) }

    private func setZoom(_ value: Double) {
        Prefs.zoom = min(max((value * 10).rounded() / 10, 0.5), 3)
        NotificationCenter.default.post(name: .themeChanged, object: nil)
    }

    @objc func setPageWidth(_ sender: NSMenuItem) {
        guard let mode = sender.representedObject as? String else { return }
        Prefs.pageWidth = mode
        NotificationCenter.default.post(name: .themeChanged, object: nil)
    }

    @objc func togglePageWidth(_ sender: Any?) {
        Prefs.pageWidth = Prefs.pageWidth == "full" ? "centered" : "full"
        NotificationCenter.default.post(name: .themeChanged, object: nil)
    }

    @objc func toggleWrap(_ sender: Any?) {
        Prefs.wrap.toggle()
        NotificationCenter.default.post(name: .themeChanged, object: nil)
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(setTheme(_:)):
            item.state = (item.representedObject as? String) == Prefs.theme.rawValue ? .on : .off
        case #selector(setThemePreset(_:)):
            item.state = (item.representedObject as? String) == Prefs.themeID ? .on : .off
        case #selector(setPageWidth(_:)):
            item.state = (item.representedObject as? String) == Prefs.pageWidth ? .on : .off
        case #selector(toggleWrap(_:)):
            item.state = Prefs.wrap ? .on : .off
        case #selector(mdActualSize(_:)):
            return Prefs.zoom != 1
        default:
            break
        }
        return true
    }
}
