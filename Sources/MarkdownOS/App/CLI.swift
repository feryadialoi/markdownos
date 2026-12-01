import AppKit

/// Headless commands, used for development checks and (later) terminal rendering.
///
///   MarkdownOS --render-diagram <source-file> --out <file.png> [--lang mermaid|c4] [--theme id] [--dark] [--scale 2]
///   MarkdownOS --render-openapi <spec> --out <file.png> [--width 900] [--theme id] [--dark] [--expand]
@MainActor
enum CLI {
    static func handle(_ args: [String]) -> Int32? {
        guard args.count >= 2, args[1].hasPrefix("--render") || args[1] == "--kitty" || args[1] == "--term" else { return nil }
        // Command-line modes never show a Dock icon or take focus.
        NSApplication.shared.setActivationPolicy(.prohibited)
        switch args[1] {
        case "--render-diagram": return renderDiagram(Array(args.dropFirst(2)))
        case "--render-openapi": return OpenAPIPreview.run(Array(args.dropFirst(2)))
        case "--render-markdown": return renderMarkdown(Array(args.dropFirst(2)))
        case "--kitty", "--term": return Terminal.run(Array(args.dropFirst(2)))
        default: return nil
        }
    }

    static func option(_ args: [String], _ name: String) -> String? {
        guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    static func theme(_ args: [String]) -> ResolvedTheme {
        let base = option(args, "--theme").flatMap(Theme.named) ?? .graphite
        return base.resolved(dark: args.contains("--dark"))
    }

    /// Renders a whole Markdown, OpenAPI or YAML/JSON file with the native document view.
    /// `width` is in points; the bitmap is `scale` times larger.
    static func renderDocument(_ path: String, width: CGFloat, theme: Theme, dark: Bool, fullWidth: Bool = false, source: Bool = false, scale: CGFloat = 2) -> NSBitmapImageRep? {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        let controller = DocumentController()
        controller.themeOverride = theme
        controller.fullWidthOverride = fullWidth
        controller.showSource = source
        controller.view.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        controller.view.frame = CGRect(x: 0, y: 0, width: width, height: 900)
        controller.view.layoutSubtreeIfNeeded()
        controller.show(text: text, fileURL: URL(fileURLWithPath: path).standardizedFileURL)
        controller.view.layoutSubtreeIfNeeded()
        // Make the whole document "visible" so lazily drawn views (table rows) exist.
        controller.view.frame.size.height = max(900, controller.contentHeight)
        controller.view.layoutSubtreeIfNeeded()
        let doc = controller.documentView
        let area = CGRect(x: 0, y: 0, width: doc.bounds.width, height: min(doc.bounds.height, controller.contentHeight))
        let pixels = CGSize(width: area.width * scale, height: area.height * scale)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(pixels.width), pixelsHigh: Int(pixels.height),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = area.size
        doc.cacheDisplay(in: area, to: rep)
        return rep
    }

    /// Whether macOS is in dark mode (for headless rendering that follows the system).
    static var systemIsDark: Bool {
        UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["AppleInterfaceStyle"] as? String == "Dark"
    }

    private static func renderMarkdown(_ args: [String]) -> Int32 {
        guard let input = args.first, let out = option(args, "--out") else {
            FileHandle.standardError.write("usage: --render-markdown <file> --out <png> [--width 1000] [--theme id] [--dark]\n".data(using: .utf8)!)
            return 2
        }
        let width = CGFloat(option(args, "--width").flatMap(Double.init) ?? 1000)
        let theme = option(args, "--theme").flatMap(Theme.named) ?? .graphite
        guard let rep = renderDocument(input, width: width, theme: theme, dark: args.contains("--dark"), fullWidth: args.contains("--full"), source: args.contains("--source")),
              let png = rep.representation(using: .png, properties: [:]) else { return 1 }
        do { try png.write(to: URL(fileURLWithPath: out)) } catch { return 1 }
        print("wrote \(out) \(Int(rep.size.width))x\(Int(rep.size.height))")
        return 0
    }

    private static func renderDiagram(_ args: [String]) -> Int32 {
        guard let input = args.first, let out = option(args, "--out") else {
            FileHandle.standardError.write("usage: --render-diagram <file> --out <png>\n".data(using: .utf8)!)
            return 2
        }
        do {
            let source = try String(contentsOfFile: input, encoding: .utf8)
            let lang = option(args, "--lang") ?? (input.hasSuffix(".c4") ? "c4" : "mermaid")
            let scene = try Diagrams.scene(source: source, language: lang, theme: theme(args))
            let scale = option(args, "--scale").flatMap(Double.init) ?? 2
            guard let png = SceneRenderer.png(scene, scale: CGFloat(scale)) else { throw DiagramError.empty }
            try png.write(to: URL(fileURLWithPath: out))
            print("wrote \(out) \(Int(scene.size.width))x\(Int(scene.size.height))")
            return 0
        } catch {
            FileHandle.standardError.write("error: \(error.localizedDescription)\n".data(using: .utf8)!)
            return 1
        }
    }
}
