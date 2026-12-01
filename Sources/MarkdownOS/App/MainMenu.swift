import AppKit

@MainActor
enum MainMenu {
    static func make(recentMenu: NSMenu) -> NSMenu {
        let main = NSMenu()

        let app = submenu(main, "MarkdownOS")
        app.addItem(withTitle: "About MarkdownOS", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(item("Settings…", #selector(AppDelegate.showSettings(_:)), ","))
        app.addItem(.separator())
        let services = NSMenu(title: "Services")
        app.addItem(withTitle: "Services", action: nil, keyEquivalent: "").submenu = services
        NSApp.servicesMenu = services
        app.addItem(.separator())
        app.addItem(withTitle: "Hide MarkdownOS", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]))
        app.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Quit MarkdownOS", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let file = submenu(main, "File")
        file.addItem(item("Open…", #selector(AppDelegate.openDocument(_:)), "o"))
        file.addItem(withTitle: "Open Recent", action: nil, keyEquivalent: "").submenu = recentMenu
        file.addItem(.separator())
        file.addItem(item("Close", #selector(NSWindow.performClose(_:)), "w"))
        file.addItem(item("Reload", #selector(DocumentWindowController.reloadDocument(_:)), "r"))
        file.addItem(item("Reveal in Finder", #selector(DocumentWindowController.revealInFinder(_:)), "r", [.command, .shift]))
        file.addItem(item("Copy File Path", #selector(DocumentWindowController.copyFilePath(_:)), "c", [.command, .option]))
        file.addItem(.separator())
        file.addItem(item("Export as PDF…", #selector(DocumentWindowController.exportPDF(_:)), "e", [.command, .shift]))
        file.addItem(item("Print…", #selector(DocumentWindowController.printDocument(_:)), "p"))

        let edit = submenu(main, "Edit")
        edit.addItem(item("Copy", #selector(NSText.copy(_:)), "c"))
        edit.addItem(item("Select All", #selector(NSText.selectAll(_:)), "a"))
        edit.addItem(.separator())
        edit.addItem(item("Find…", #selector(DocumentWindowController.showFind(_:)), "f"))

        let view = submenu(main, "View")
        view.addItem(item("Show Source", #selector(DocumentWindowController.toggleSource(_:)), "u", [.command, .option]))
        view.addItem(.separator())
        view.addItem(item("Show Files", #selector(DocumentWindowController.showFiles(_:)), "1"))
        view.addItem(item("Show Outline", #selector(DocumentWindowController.showOutline(_:)), "2"))
        view.addItem(item("Toggle Sidebar", #selector(NSSplitViewController.toggleSidebar(_:)), "s", [.command, .control]))
        view.addItem(.separator())
        let theme = NSMenu(title: "Theme")
        for preset in Theme.all {
            let t = item(preset.name, #selector(AppDelegate.setThemePreset(_:)), "")
            t.representedObject = preset.id
            theme.addItem(t)
        }
        theme.addItem(.separator())
        for (title, raw) in [("System Appearance", "system"), ("Light", "light"), ("Dark", "dark")] {
            let t = item(title, #selector(AppDelegate.setTheme(_:)), "")
            t.representedObject = raw
            theme.addItem(t)
        }
        view.addItem(withTitle: "Theme", action: nil, keyEquivalent: "").submenu = theme
        view.addItem(.separator())
        for (title, raw, key) in [("Centered Page", "centered", "["), ("Full Width Page", "full", "]")] {
            let t = item(title, #selector(AppDelegate.setPageWidth(_:)), key, [.command, .control])
            t.representedObject = raw
            view.addItem(t)
        }
        view.addItem(.separator())
        view.addItem(item("Zoom In", #selector(AppDelegate.mdZoomIn(_:)), "="))
        view.addItem(item("Zoom Out", #selector(AppDelegate.mdZoomOut(_:)), "-"))
        view.addItem(item("Actual Size", #selector(AppDelegate.mdActualSize(_:)), "0"))
        view.addItem(.separator())
        view.addItem(item("Wrap Code Lines", #selector(AppDelegate.toggleWrap(_:)), "z", [.option]))
        view.addItem(.separator())
        view.addItem(item("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]))

        let go = submenu(main, "Go")
        go.addItem(item("Back", #selector(DocumentWindowController.goBack(_:)), "["))
        go.addItem(item("Forward", #selector(DocumentWindowController.goForward(_:)), "]"))

        let window = submenu(main, "Window")
        window.addItem(item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"))
        window.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        window.addItem(.separator())
        window.addItem(withTitle: "Bring All to Front", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        NSApp.windowsMenu = window

        return main
    }

    private static func submenu(_ main: NSMenu, _ title: String) -> NSMenu {
        let menu = NSMenu(title: title)
        main.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = menu
        return menu
    }

    private static func item(_ title: String, _ action: Selector, _ key: String, _ mods: NSEvent.ModifierFlags = [.command]) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = mods
        return item
    }
}
