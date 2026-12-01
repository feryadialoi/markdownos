import Foundation

enum ThemeMode: String {
    case system, light, dark
}

/// Settings kept in UserDefaults and shared by every window.
enum Prefs {
    private static let defaults = UserDefaults.standard

    static var theme: ThemeMode {
        get { ThemeMode(rawValue: defaults.string(forKey: "theme") ?? "") ?? .system }
        set { defaults.set(newValue.rawValue, forKey: "theme") }
    }

    static var themeID: String {
        get { defaults.string(forKey: "themeID") ?? "graphite" }
        set { defaults.set(newValue, forKey: "themeID") }
    }

    static var zoom: Double {
        get { let z = defaults.double(forKey: "zoom"); return z == 0 ? 1 : z }
        set { defaults.set(newValue, forKey: "zoom") }
    }

    /// "centered" (one reading column) or "full" (blocks span the window).
    static var pageWidth: String {
        get { defaults.string(forKey: "pageWidth") ?? "centered" }
        set { defaults.set(newValue, forKey: "pageWidth") }
    }

    static var wrap: Bool {
        get { defaults.bool(forKey: "wrap") }
        set { defaults.set(newValue, forKey: "wrap") }
    }

    static var recent: [String] {
        get { defaults.stringArray(forKey: "recent") ?? [] }
        set { defaults.set(newValue, forKey: "recent") }
    }

    static func addRecent(_ url: URL) {
        var list = recent.filter { $0 != url.path }
        list.insert(url.path, at: 0)
        recent = Array(list.prefix(15))
    }

    static var session: [[String: String]] {
        get { defaults.array(forKey: "session") as? [[String: String]] ?? [] }
        set { defaults.set(newValue, forKey: "session") }
    }
}
