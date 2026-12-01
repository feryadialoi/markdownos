import AppKit

enum SidebarMode: String {
    case files, outline
}

struct OutlineItem: Identifiable, Hashable {
    let id: String
    let level: Int
    let text: String
}

/// State of one window: folder tree, current file, outline and history.
@MainActor
final class WindowModel: ObservableObject {
    @Published private(set) var root: URL
    @Published private(set) var tree: [FileNode] = []
    @Published private(set) var currentFile: URL?
    @Published private(set) var outline: [OutlineItem] = []
    @Published var activeHeading: String?
    @Published var sidebarMode: SidebarMode = SidebarMode(rawValue: UserDefaults.standard.string(forKey: "sidebarMode") ?? "") ?? .files {
        didSet { UserDefaults.standard.set(sidebarMode.rawValue, forKey: "sidebarMode") }
    }
    @Published var filter = ""
    @Published var expanded: Set<URL> = []
    @Published var hovered: String?

    private var backStack: [URL] = []
    private var forwardStack: [URL] = []
    var canGoBack: Bool { !backStack.isEmpty }
    var canGoForward: Bool { !forwardStack.isEmpty }

    let document = DocumentController()
    weak var window: NSWindow?

    private var fileWatcher: FileWatcher?
    private var folderWatcher: FolderWatcher?

    init(root: URL) {
        self.root = root
        document.onOutline = { [weak self] items in self?.outline = items }
        document.onActiveHeading = { [weak self] id in
            if self?.activeHeading != id { self?.activeHeading = id }
        }
        document.onOpenLocal = { [weak self] url, anchor in self?.openLocal(url, anchor: anchor) }
        setRoot(root)
    }

    func stop() {
        fileWatcher = nil
        folderWatcher = nil
    }

    // MARK: Folder

    struct FileRow { let node: FileNode; let depth: Int }

    /// Tree rows currently shown: expanded folders open, or a flat list when filtering.
    func visibleFiles() -> [FileRow] {
        let q = filter.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty { return FileNode.search(root, matching: q).map { FileRow(node: $0, depth: 0) } }
        var out: [FileRow] = []
        func walk(_ nodes: [FileNode], _ depth: Int) {
            for n in nodes {
                out.append(FileRow(node: n, depth: depth))
                if n.isDirectory, expanded.contains(n.url), let kids = n.children { walk(kids, depth + 1) }
            }
        }
        walk(tree, 0)
        return out
    }

    func visibleOutline() -> [OutlineItem] {
        let q = filter.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return outline }
        return outline.filter { $0.text.localizedCaseInsensitiveContains(q) }
    }

    func toggleExpanded(_ url: URL) {
        if expanded.contains(url) { expanded.remove(url) } else { expanded.insert(url) }
    }

    private func setRoot(_ url: URL) {
        root = url
        tree = FileNode.children(of: url)
        folderWatcher = FolderWatcher(url: url) { [weak self] in
            guard let self else { return }
            self.tree = FileNode.children(of: self.root)
        }
    }

    // MARK: Navigation

    func open(_ input: URL, anchor: String? = nil, recordHistory: Bool = true) {
        let url = input.standardizedFileURL
        if recordHistory, let current = currentFile, current != url {
            backStack.append(current)
            forwardStack.removeAll()
        }
        if !url.path.hasPrefix(root.path + "/") {
            setRoot(url.deletingLastPathComponent())
        }
        currentFile = url
        var dir = url.deletingLastPathComponent()
        while dir.path.hasPrefix(root.path + "/") {
            expanded.insert(dir)
            dir.deleteLastPathComponent()
        }
        outline = []
        activeHeading = nil
        fileWatcher = FileWatcher(url: url) { [weak self] in self?.load(anchor: nil) }
        load(anchor: anchor)
        updateTitle()
    }

    func goBack() {
        guard let previous = backStack.popLast() else { return }
        if let current = currentFile { forwardStack.append(current) }
        open(previous, recordHistory: false)
    }

    func goForward() {
        guard let next = forwardStack.popLast() else { return }
        if let current = currentFile { backStack.append(current) }
        open(next, recordHistory: false)
    }

    func reload() { load(anchor: nil) }

    func showEmpty() {
        document.showEmpty(title: root.lastPathComponent)
        updateTitle()
    }

    func scrollTo(heading id: String) {
        activeHeading = id
        document.scrollTo(heading: id)
    }

    private func load(anchor: String?) {
        guard let url = currentFile else { return showEmpty() }
        do {
            let data = try Data(contentsOf: url)
            document.show(text: String(decoding: data, as: UTF8.self), fileURL: url)
            if let anchor { document.scrollTo(heading: anchor) }
        } catch {
            document.showError("Cannot read \(url.path): \(error.localizedDescription)")
        }
    }

    func updateTitle() {
        guard let window else { return }
        if let file = currentFile {
            window.title = file.lastPathComponent
            let dir = file.deletingLastPathComponent().path
            let base = root.deletingLastPathComponent().path
            window.subtitle = dir.hasPrefix(base + "/") ? String(dir.dropFirst(base.count + 1)) : dir
            window.representedURL = file
        } else {
            window.title = root.lastPathComponent
            window.subtitle = ""
            window.representedURL = root
        }
    }

    func openLocal(_ url: URL, anchor: String?) {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else {
            NSSound.beep()
            return
        }
        if isDir.boolValue {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else if FileNode.isViewable(url) {
            open(url, anchor: anchor)
        } else if url.pathExtension == "app" || FileManager.default.isExecutableFile(atPath: url.path) {
            // Never launch programs from a link in a document.
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            NSWorkspace.shared.open(url)
        }
    }
}
