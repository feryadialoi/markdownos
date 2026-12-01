import Foundation

/// A file or folder in the sidebar tree. Children load when a folder is expanded.
final class FileNode: Identifiable, Hashable {
    let url: URL
    let isDirectory: Bool
    var id: URL { url }
    var name: String { url.lastPathComponent }

    lazy var children: [FileNode]? = isDirectory ? FileNode.children(of: url) : nil

    init(url: URL, isDirectory: Bool) {
        self.url = url
        self.isDirectory = isDirectory
    }

    var symbol: String {
        if isDirectory { return "folder" }
        switch url.pathExtension.lowercased() {
        case "yaml", "yml", "json": return "curlybraces"
        default: return "doc.text"
        }
    }

    static let viewableExtensions: Set<String> = ["md", "markdown", "mdown", "mkd", "mdx", "yaml", "yml", "json"]
    static let skippedFolders: Set<String> = ["node_modules", "build", "target", "dist", "DerivedData", "Pods", "__pycache__", "vendor"]

    static func isViewable(_ url: URL) -> Bool {
        viewableExtensions.contains(url.pathExtension.lowercased())
    }

    static func children(of dir: URL) -> [FileNode] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey]
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants])
        else { return [] }
        var nodes: [FileNode] = items.compactMap { url in
            let values = try? url.resourceValues(forKeys: Set(keys))
            let isDir = (values?.isDirectory ?? false) && !(values?.isPackage ?? false)
            if isDir {
                guard !skippedFolders.contains(url.lastPathComponent), containsViewable(url) else { return nil }
                return FileNode(url: url, isDirectory: true)
            }
            return isViewable(url) ? FileNode(url: url, isDirectory: false) : nil
        }
        nodes.sort { a, b in
            if a.isDirectory != b.isDirectory { return a.isDirectory }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
        return nodes
    }

    /// True when the folder holds a viewable file somewhere below it. Stops early, and
    /// gives up (assumes yes) after a bounded number of entries so huge trees stay fast.
    private static func containsViewable(_ dir: URL) -> Bool {
        guard let walker = FileManager.default.enumerator(
            at: dir, includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return false }
        var seen = 0
        for case let url as URL in walker {
            seen += 1
            if seen > 4000 { return true }
            if skippedFolders.contains(url.lastPathComponent) {
                walker.skipDescendants()
                continue
            }
            if isViewable(url) { return true }
        }
        return false
    }

    /// Flat list of viewable files below `root` whose name contains `query`.
    static func search(_ root: URL, matching query: String, limit: Int = 400) -> [FileNode] {
        guard let walker = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var out: [FileNode] = []
        for case let url as URL in walker {
            if skippedFolders.contains(url.lastPathComponent) { walker.skipDescendants(); continue }
            if isViewable(url), url.lastPathComponent.localizedCaseInsensitiveContains(query) {
                out.append(FileNode(url: url, isDirectory: false))
                if out.count >= limit { break }
            }
        }
        return out.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func == (a: FileNode, b: FileNode) -> Bool { a.url == b.url }
    func hash(into hasher: inout Hasher) { hasher.combine(url) }
}
