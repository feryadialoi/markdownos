import SwiftUI

@MainActor
final class SettingsModel: ObservableObject {
    @Published var themeID: String = Prefs.themeID { didSet { ThemeStore.select(themeID) } }
    @Published var appearance: String = Prefs.theme.rawValue {
        didSet {
            Prefs.theme = ThemeMode(rawValue: appearance) ?? .system
            (NSApp.delegate as? AppDelegate)?.applyTheme()
        }
    }
    @Published var zoom: Double = Prefs.zoom {
        didSet {
            Prefs.zoom = zoom
            NotificationCenter.default.post(name: .themeChanged, object: nil)
        }
    }
    @Published var pageWidth: String = Prefs.pageWidth {
        didSet {
            Prefs.pageWidth = pageWidth
            NotificationCenter.default.post(name: .themeChanged, object: nil)
        }
    }
    @Published var wrap: Bool = Prefs.wrap {
        didSet {
            Prefs.wrap = wrap
            NotificationCenter.default.post(name: .themeChanged, object: nil)
        }
    }

    func refresh() {
        if themeID != Prefs.themeID { themeID = Prefs.themeID }
        if appearance != Prefs.theme.rawValue { appearance = Prefs.theme.rawValue }
        if zoom != Prefs.zoom { zoom = Prefs.zoom }
        if wrap != Prefs.wrap { wrap = Prefs.wrap }
        if pageWidth != Prefs.pageWidth { pageWidth = Prefs.pageWidth }
    }
}

struct SettingsView: View {
    @ObservedObject var model: SettingsModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Form {
            Section("Theme") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 132), spacing: 12)], spacing: 12) {
                    ForEach(Theme.all, id: \.id) { theme in
                        ThemeCard(theme: theme, dark: scheme == .dark, selected: model.themeID == theme.id)
                            .onTapGesture { model.themeID = theme.id }
                    }
                }
                .padding(.vertical, 4)
                Text("Applies to text, code, tables, Mermaid, C4 and OpenAPI. A diagram can override it with %%{ theme: ocean }%%.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Appearance") {
                Picker("Mode", selection: $model.appearance) {
                    Text("System").tag("system")
                    Text("Light").tag("light")
                    Text("Dark").tag("dark")
                }
                .pickerStyle(.segmented)
                Picker("Page width", selection: $model.pageWidth) {
                    Text("Centered").tag("centered")
                    Text("Full width").tag("full")
                }
                .pickerStyle(.segmented)
                HStack {
                    Text("Text size")
                    Slider(value: $model.zoom, in: 0.8...1.6, step: 0.1) {
                        EmptyView()
                    } minimumValueLabel: {
                        Image(systemName: "textformat.size.smaller")
                    } maximumValueLabel: {
                        Image(systemName: "textformat.size.larger")
                    }
                    Text("\(Int(model.zoom * 100))%").monospacedDigit().foregroundStyle(.secondary).frame(width: 44, alignment: .trailing)
                }
            }
            Section("Code") {
                Toggle("Wrap long lines", isOn: $model.wrap)
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// A small preview of a theme: background, text lines, a node, an edge and the C4 family.
private struct ThemeCard: View {
    let theme: Theme
    let dark: Bool
    let selected: Bool

    var body: some View {
        let t = theme.resolved(dark: dark)
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: t.background))
                VStack(alignment: .leading, spacing: 5) {
                    Capsule().fill(Color(nsColor: t.text)).frame(width: 54, height: 4)
                    Capsule().fill(Color(nsColor: t.secondaryText)).frame(width: 76, height: 3)
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(Color(nsColor: t.nodeFill))
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color(nsColor: t.nodeStroke), lineWidth: 1))
                            .frame(width: 30, height: 18)
                        Rectangle().fill(Color(nsColor: t.edge)).frame(width: 14, height: 1.2)
                        RoundedRectangle(cornerRadius: 4).fill(Color(nsColor: t.c4System)).frame(width: 30, height: 18)
                    }
                    HStack(spacing: 3) {
                        ForEach([t.c4Person, t.c4Container, t.c4Component, t.accent], id: \.self) { c in
                            Circle().fill(Color(nsColor: c)).frame(width: 8, height: 8)
                        }
                    }
                }
                .padding(9)
            }
            .frame(height: 74)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? Color.accentColor : Color(nsColor: t.border), lineWidth: selected ? 2 : 1))
            HStack(spacing: 4) {
                if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor) }
                Text(theme.name).font(.callout.weight(selected ? .semibold : .regular))
            }
        }
        .contentShape(Rectangle())
    }
}

@MainActor
final class SettingsWindowController: NSWindowController {
    static let shared = SettingsWindowController()
    private let model = SettingsModel()

    private init() {
        let host = NSHostingController(rootView: SettingsView(model: model))
        let window = NSWindow(contentViewController: host)
        window.title = "Settings"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.center()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func present() {
        model.refresh()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }
}
