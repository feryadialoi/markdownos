import SwiftUI

/// Flat navigator in the style of the Rex terminal: text tabs, compact rows, thin gray
/// icons, a soft pill for the selection, and a surface that matches the document theme.
struct SidebarView: View {
    @ObservedObject var model: WindowModel

    private var theme: ResolvedTheme { ThemeStore.resolved() }

    var body: some View {
        let t = theme
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                tab(.files, "Files", t)
                tab(.outline, "Outline", t)
                Spacer()
            }
            .padding(.horizontal, 10)
            .frame(height: 34)

            Rectangle().fill(Color(nsColor: t.border)).frame(height: 1)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        if model.sidebarMode == .files { fileRows(t) } else { outlineRows(t) }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 8)
                }
                .onChange(of: model.activeHeading) { _, id in
                    if model.sidebarMode == .outline, let id { withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(id) } }
                }
            }

            Rectangle().fill(Color(nsColor: t.border)).frame(height: 1)
            filterField(t)
        }
        .background(Color(nsColor: t.surface).ignoresSafeArea())
    }

    // MARK: Tabs

    private func tab(_ mode: SidebarMode, _ title: String, _ t: ResolvedTheme) -> some View {
        let on = model.sidebarMode == mode
        return Text(title)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(Color(nsColor: on ? t.text : t.tertiaryText))
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 6).fill(on ? Color(nsColor: t.surfaceStrong) : .clear))
            .contentShape(Rectangle())
            .onTapGesture { model.sidebarMode = mode }
            .help(mode == .files ? "Files (⌘1)" : "Outline (⌘2)")
    }

    // MARK: Files

    @ViewBuilder
    private func fileRows(_ t: ResolvedTheme) -> some View {
        sectionLabel(model.root.lastPathComponent, t)
        ForEach(model.visibleFiles(), id: \.node.url) { row in
            fileRow(row.node, depth: row.depth, t)
        }
    }

    private func fileRow(_ node: FileNode, depth: Int, _ t: ResolvedTheme) -> some View {
        let selected = node.url == model.currentFile
        let hovered = model.hovered == node.url.path
        let expanded = model.expanded.contains(node.url)
        return HStack(spacing: 6) {
            Group {
                if node.isDirectory {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8.5, weight: .semibold))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                } else {
                    Color.clear
                }
            }
            .frame(width: 10)
            .foregroundStyle(Color(nsColor: t.tertiaryText))
            Image(systemName: node.symbol)
                .font(.system(size: 11, weight: .regular))
                .foregroundStyle(Color(nsColor: selected ? t.secondaryText : t.tertiaryText))
                .frame(width: 14)
            Text(node.name)
                .font(.system(size: 12.5, weight: selected ? .medium : .regular))
                .foregroundStyle(Color(nsColor: selected ? t.text : t.secondaryText))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
        }
        .padding(.leading, CGFloat(depth) * 14 + 4)
        .padding(.trailing, 6)
        .frame(height: 24)
        .background(RoundedRectangle(cornerRadius: 5).fill(rowFill(selected: selected, hovered: hovered, t)))
        .contentShape(Rectangle())
        .onHover { inside in model.hovered = inside ? node.url.path : (model.hovered == node.url.path ? nil : model.hovered) }
        .onTapGesture {
            if node.isDirectory { model.toggleExpanded(node.url) } else { model.open(node.url) }
        }
        .help(node.url.path)
    }

    // MARK: Outline

    @ViewBuilder
    private func outlineRows(_ t: ResolvedTheme) -> some View {
        let items = model.visibleOutline()
        let minLevel = model.outline.map(\.level).min() ?? 1
        if items.isEmpty {
            Text(model.outline.isEmpty ? "No headings" : "No matches")
                .font(.system(size: 12))
                .foregroundStyle(Color(nsColor: t.tertiaryText))
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
        }
        ForEach(items) { item in
            outlineRow(item, depth: item.level - minLevel, t)
                .id(item.id)
        }
    }

    private func outlineRow(_ item: OutlineItem, depth: Int, _ t: ResolvedTheme) -> some View {
        let active = item.id == model.activeHeading
        let hovered = model.hovered == "h:" + item.id
        return HStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 1)
                .fill(active ? Color(nsColor: t.accent) : .clear)
                .frame(width: 2, height: 14)
                .padding(.trailing, 8)
            Text(item.text)
                .font(.system(size: depth == 0 ? 12.5 : 12, weight: depth == 0 ? .medium : .regular))
                .foregroundStyle(Color(nsColor: active ? t.text : (depth >= 2 ? t.tertiaryText : t.secondaryText)))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .padding(.leading, CGFloat(depth) * 12 + 2)
        .padding(.trailing, 6)
        .frame(height: 24)
        .background(RoundedRectangle(cornerRadius: 5).fill(rowFill(selected: active, hovered: hovered, t)))
        .contentShape(Rectangle())
        .onHover { inside in model.hovered = inside ? "h:" + item.id : (model.hovered == "h:" + item.id ? nil : model.hovered) }
        .onTapGesture { model.scrollTo(heading: item.id) }
        .help(item.text)
    }

    // MARK: Pieces

    private func rowFill(selected: Bool, hovered: Bool, _ t: ResolvedTheme) -> Color {
        if selected { return Color(nsColor: t.surfaceStrong) }
        if hovered { return Color(nsColor: t.surfaceStrong.withAlphaComponent(0.5)) }
        return .clear
    }

    private func sectionLabel(_ text: String, _ t: ResolvedTheme) -> some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .semibold))
            .kerning(0.6)
            .foregroundStyle(Color(nsColor: t.tertiaryText))
            .lineLimit(1)
            .padding(.horizontal, 6)
            .padding(.top, 2)
            .padding(.bottom, 4)
    }

    private func filterField(_ t: ResolvedTheme) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 10.5))
                .foregroundStyle(Color(nsColor: t.tertiaryText))
            TextField(model.sidebarMode == .files ? "Filter files" : "Filter headings", text: $model.filter)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
            if !model.filter.isEmpty {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(Color(nsColor: t.tertiaryText))
                    .onTapGesture { model.filter = "" }
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 30)
    }
}
