import SwiftUI

// Keep the launch control in layout so the return path follows window resizing.
struct SearchOriginKey: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

/// Every entry point uses the same capsule, with just the label adapted to the available space.
struct SearchLauncher: View {
    enum Placement {
        case welcome, hub, toolbar, compact

        var width: CGFloat {
            switch self {
            case .welcome: 424
            case .hub: 300
            case .toolbar: 142
            case .compact: 36
            }
        }
    }

    @ObservedObject var workspace: Workspace
    let placement: Placement

    var body: some View {
        Button {
            workspace.openGlobalSearch()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: placement == .welcome ? 17 : 14, weight: .medium))
                if placement != .compact {
                    Text(placement == .toolbar ? "Search" : "Search OutBuild")
                        .font(.system(size: placement == .welcome ? 16 : 13))
                    Spacer(minLength: 0)
                    Text("⌘K").font(.callout).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, placement == .compact ? 0 : 15)
            .frame(width: placement.width, height: placement == .welcome ? 46 : 36)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .outbuildFloatingGlassCapsule()
        .help("Search OutBuild (⌘K)")
        .accessibilityLabel("Search OutBuild")
        .opacity(workspace.showCommandPalette ? 0 : 1)
        .allowsHitTesting(!workspace.showCommandPalette)
        .anchorPreference(key: SearchOriginKey.self, value: .bounds) { $0 }
    }
}

/// Two resting positions, independent of result count. The editor and the
/// results share a single animated origin so their gap stays constant.
struct SearchSurfaceLayout {
    let editor: CGRect
    let resultsHeight: CGFloat
    static let gap: CGFloat = 8
    static let rowHeight: CGFloat = 54
    static let sectionHeight: CGFloat = 30

    init(size: CGSize, resultCount: Int?, reduceMotion: Bool, sectionCount: Int = 0) {
        let width = min(608, max(0, size.width - 48))
        let raisedTop = min(116, size.height * 0.12)
        let idleTop = min(220, size.height * 0.28)
        let top = max(24, (resultCount == nil && !reduceMotion ? idleTop : raisedTop) - 16)
        editor = CGRect(x: (size.width - width) / 2, y: top, width: width, height: 60)
        guard let resultCount else {
            resultsHeight = 0
            return
        }
        let rows = CGFloat(min(6, resultCount)) * (Self.rowHeight + 2)
        let contentHeight = resultCount == 0 ? 106 : rows + 14 + CGFloat(sectionCount) * Self.sectionHeight
        resultsHeight = min(contentHeight, max(0, size.height - editor.maxY - Self.gap - 22))
    }
}

/// Global search for workspace items and the installed CLI catalog.
struct WorkspaceSearch: View {
    @ObservedObject var workspace: Workspace
    let origin: CGRect?
    let size: CGSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expanded = false
    @State private var closing = false
    @State private var browsing = false
    @State private var query = ""
    @State private var catalog: [CatalogCommand] = []
    @State private var catalogLoading = true
    @State private var catalogError: String?
    @State private var selectedIndex = 0
    @FocusState private var searchFocused: Bool

    private var searchText: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var filteredItems: [CommandPaletteItem] {
        let scope = workspace.globalSearchScope
        let terms = searchText.split(whereSeparator: \.isWhitespace).map(String.init)
        if scope == .currentView {
            return [CommandPaletteItem(
                id: "filter", category: "This View",
                title: searchText.isEmpty ? "Clear Filter" : "Filter Current View",
                subtitle: searchText, icon: "line.3.horizontal.decrease",
                shortcut: nil, destination: .filterCurrentView(searchText)
            )]
        }

        let commands = catalog.filter { $0.matchesSearch(terms) }.map { command in
            CommandPaletteItem(id: "cli:\(command.id)", category: "CLI",
                               title: command.path, subtitle: command.summary, icon: "terminal",
                               shortcut: nil, destination: .cliCommand(command))
        }
        if scope == .cli { return SearchMatches.ranked(commands, query: searchText) }

        let items = workspace.commandPaletteItems
        if terms.isEmpty { return items + commands }
        let matches = items.filter { item in
            terms.allSatisfy { term in
                [item.title, item.subtitle, item.category].contains { $0.localizedCaseInsensitiveContains(term) }
            }
        }
        return SearchMatches.ranked(matches + commands, query: searchText)
    }

    private var wantsResults: Bool {
        browsing || !searchText.isEmpty || workspace.globalSearchScope == .currentView
    }

    var body: some View {
        let results = wantsResults ? filteredItems : []
        let showing = expanded && wantsResults
        let sections = SearchMatches.headings(for: results, showTopHit: !searchText.isEmpty)
        let layout = SearchSurfaceLayout(size: size, resultCount: showing ? results.count : nil,
                                         reduceMotion: reduceMotion, sectionCount: sections.count)
        let source = origin.flatMap { $0.intersects(CGRect(origin: .zero, size: size)) ? $0 : nil }
        let field = expanded || reduceMotion ? layout.editor : source ?? layout.editor

        ZStack(alignment: .topLeading) {
            Color.black.opacity(expanded ? 0.25 : 0)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { dismiss() }
                .accessibilityHidden(true)

            // The overlay never contributes to the field's measured size.
            // Fade rows at full size, including while the field reverses course.
            searchField
                .frame(width: layout.editor.width, height: layout.editor.height, alignment: .leading)
                .frame(width: field.width, height: field.height, alignment: .leading)
                .clipShape(Capsule())
                .outbuildFloatingGlassCapsule()
                .background(searchBacking, in: Capsule())
                .shadow(color: .black.opacity(expanded ? 0.18 : 0), radius: 16, y: 7)
                .overlay(alignment: .top) {
                    if showing {
                        resultList(results, sections: sections)
                            .frame(width: layout.editor.width, height: layout.resultsHeight)
                            .outbuildFloatingGlassPanel(cornerRadius: 24)
                            .background(searchBacking, in: .rect(cornerRadius: 24))
                            .shadow(color: .black.opacity(0.15), radius: 18, y: 9)
                            .offset(y: layout.editor.height + SearchSurfaceLayout.gap)
                            .transition(.opacity.animation(.easeOut(duration: 0.13)))
                    }
                }
                .environment(\.colorScheme, .dark)
                .offset(x: field.minX, y: field.minY)
                .animation(reduceMotion ? nil : .spring(duration: 0.29, bounce: 0.04), value: wantsResults)
        }
        .defaultFocus($searchFocused, true)
        .task {
            if workspace.cliCatalog.isEmpty {
                await loadCatalog()
            } else {
                catalog = workspace.cliCatalog
                catalogLoading = false
            }
        }
        .onAppear { present() }
        .onChange(of: workspace.globalSearchSession) {
            if expanded && workspace.globalSearchScope == .all {
                dismiss()
            } else {
                present()
            }
        }
        .onChange(of: workspace.globalSearchScope) {
            selectedIndex = 0
            searchFocused = true
        }
        .onChange(of: query) {
            selectedIndex = 0
            if !searchText.isEmpty { browsing = false }
        }
        .onExitCommand { dismiss() }
        .onKeyPress(.upArrow) {
            if !results.isEmpty {
                selectedIndex = max(0, selectedIndex - 1)
            }
            return .handled
        }
        .onKeyPress(.downArrow) {
            if !wantsResults {
                browsing = true
            } else if !results.isEmpty {
                selectedIndex = min(results.count - 1, selectedIndex + 1)
            }
            return .handled
        }
    }

    private var motion: Animation {
        reduceMotion ? .easeOut(duration: 0.1) : .smooth(duration: closing ? 0.23 : 0.29)
    }

    private func present() {
        closing = false
        browsing = workspace.globalSearchScope == .cli
        selectedIndex = 0
        query = workspace.globalSearchScope == .currentView ? workspace.searchQuery : ""
        searchFocused = true
        withAnimation(motion) { expanded = true }
    }

    private var prompt: String {
        switch workspace.globalSearchScope {
        case .all: "Search OutBuild"
        case .cli: "Search CLI commands"
        case .currentView: "Filter current view"
        }
    }

    // Dim underlying text without applying a blur to the editor or result rows.
    private var searchBacking: Color {
        Color(red: 0.055, green: 0.065, blue: 0.085).opacity(0.94)
    }

    private var scopeMenu: some View {
        Menu {
            ForEach(GlobalSearchScope.allCases.filter { $0 != .currentView || workspace.canFilterCurrentView }, id: \.self) { scope in
                Button {
                    workspace.globalSearchScope = scope
                    browsing = true
                    selectedIndex = 0
                    searchFocused = true
                } label: {
                    let label = scope == .all ? "Browse All" : scope.rawValue
                    if workspace.globalSearchScope == scope {
                        Label(label, systemImage: "checkmark")
                    } else {
                        Text(label)
                    }
                }
            }
        } label: {
            Image(systemName: workspace.globalSearchScope == .cli ? "terminal" :
                    workspace.globalSearchScope == .currentView ? "line.3.horizontal.decrease.circle" : "magnifyingglass")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(.white.opacity(0.8))
                .frame(width: 28, height: 34)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Choose search scope")
        .accessibilityLabel("Search scope")
        .accessibilityValue(workspace.globalSearchScope.rawValue)
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            scopeMenu
                .scaleEffect(expanded || reduceMotion ? 1 : 0.72)
            TextField(prompt, text: $query, prompt: Text(prompt).foregroundColor(.white.opacity(0.7)))
                .textFieldStyle(.plain)
                .font(.system(size: 23))
                .focused($searchFocused)
                .onSubmit { executeSelected() }
                .accessibilityHint("Type to search or press Down Arrow to browse.")
                .opacity(expanded ? 1 : 0.01)
            if !query.isEmpty || browsing || workspace.globalSearchScope != .all {
                Button {
                    query = ""
                    browsing = false
                    workspace.globalSearchScope = .all
                    searchFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 18))
                        .frame(width: 32, height: 32)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white.opacity(0.75))
                .accessibilityLabel("Clear Search")
            }
        }
        .padding(.leading, expanded ? 17 : min(12, max(0, ((origin?.width ?? 54) - 28) / 2)))
        .padding(.trailing, 14)
        .frame(maxHeight: .infinity)
        .contentShape(Capsule())
    }

    @ViewBuilder
    private func resultList(_ results: [CommandPaletteItem], sections: [Int: String]) -> some View {
        if results.isEmpty {
            emptyResults
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(results.enumerated()), id: \.element.id) { index, item in
                            if let heading = sections[index] {
                                Text(heading)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.white.opacity(0.75))
                                    .padding(.horizontal, 13)
                                    .frame(height: SearchSurfaceLayout.sectionHeight - 2)
                                    .accessibilityAddTraits(.isHeader)
                            }
                            Button { execute(item) } label: {
                                SearchResultRow(item: item, selected: index == selectedIndex)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(item.title)
                            .accessibilityHint(item.subtitle)
                            .accessibilityAddTraits(index == selectedIndex ? .isSelected : [])
                            .id(item.id)
                        }
                    }
                    .padding(8)
                    .id("search-start")
                }
                .frame(maxHeight: .infinity)
                .onChange(of: results.first?.id) {
                    proxy.scrollTo("search-start", anchor: .top)
                }
                .onChange(of: selectedIndex) { _, idx in
                    if results.indices.contains(idx) {
                        proxy.scrollTo(results[idx].id)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var emptyResults: some View {
        VStack(spacing: 8) {
            if workspace.globalSearchScope == .cli && catalogLoading {
                ProgressView("Loading CLI commands…")
            } else if workspace.globalSearchScope == .cli, let catalogError {
                Text(catalogError)
                Button("Retry") { Task { await loadCatalog() } }
            } else {
                Text("No results for “\(searchText)”")
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(16)
    }

    private func loadCatalog() async {
        catalogLoading = true
        defer { catalogLoading = false }
        catalogError = nil
        do {
            catalog = try await OutBuildSystemClient.commandCatalog()
        } catch {
            catalogError = error.localizedDescription
        }
    }

    private func executeSelected() {
        guard wantsResults else {
            browsing = true
            return
        }
        let results = filteredItems
        guard results.indices.contains(selectedIndex) else { return }
        execute(results[selectedIndex])
    }

    private func execute(_ item: CommandPaletteItem) {
        dismiss(then: item)
    }

    private func dismiss(then item: CommandPaletteItem? = nil) {
        guard !closing else { return }
        closing = true
        searchFocused = false
        let session = workspace.globalSearchSession
        withAnimation(motion, completionCriteria: .logicallyComplete) {
            expanded = false
        } completion: {
            guard closing, workspace.globalSearchSession == session else { return }
            workspace.showCommandPalette = false
            if let item { workspace.jump(to: item.destination) }
        }
    }
}

private extension CommandPaletteItem {
    var isCommand: Bool {
        if case .cliCommand = destination { return true }
        return false
    }
}

/// Select the strongest title match before grouping the remaining destinations.
/// Keep the CLI catalog's flag and description matches available below direct hits.
enum SearchMatches {
    static func ranked(_ items: [CommandPaletteItem], query: String) -> [CommandPaletteItem] {
        guard !query.isEmpty else { return items }
        let needle = query.lowercased()
        func score(_ item: CommandPaletteItem) -> Int {
            let title = item.title.lowercased()
            let name = item.isCommand && title.hasPrefix("outbuild ") ? String(title.dropFirst(9)) : title
            if title == needle || name == needle { return 0 }
            if name.hasPrefix(needle) || title.hasPrefix(needle) { return 1 }
            if name.split(whereSeparator: \.isWhitespace).contains(where: { $0 == needle }) { return 2 }
            let words = item.subtitle.lowercased().split { !$0.isLetter && !$0.isNumber }
            if words.contains(where: { $0 == needle }) { return 3 }
            if words.contains(where: { $0.hasPrefix(needle) }) { return 4 }
            return name.contains(needle) ? 5 : 6
        }
        let sorted = items.map { ($0, score($0)) }.sorted { $0.1 < $1.1 }.map { $0.0 }
        guard let first = sorted.first else { return [] }
        let rest = sorted.dropFirst()
        return [first] + rest.filter { !$0.isCommand } + rest.filter(\.isCommand)
    }

    static func headings(for items: [CommandPaletteItem], showTopHit: Bool) -> [Int: String] {
        var headings = [Int: String]()
        for index in items.indices where index > 0 {
            if (showTopHit && index == 1) || items[index].isCommand != items[index - 1].isCommand {
                headings[index] = items[index].isCommand ? "CLI Commands" : "Workspace"
            }
        }
        return headings
    }
}

private struct SearchResultRow: View {
    let item: CommandPaletteItem
    let selected: Bool

    var body: some View {
        HStack(spacing: 13) {
            Group {
                if case .agent(let actor) = item.destination {
                    ProviderMark(actor: actor, size: 24)
                } else {
                    Image(systemName: item.icon)
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(item.isCommand ? .white.opacity(0.82) : OutBuildTheme.signal)
                }
            }
            .frame(width: 26)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.system(size: 14.5, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .help(item.title)
                if !item.subtitle.isEmpty {
                    Text(item.subtitle)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.white.opacity(selected ? 0.90 : 0.76))
                        .lineLimit(2)
                        .help(item.subtitle)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)

            if let shortcut = item.shortcut {
                Text(shortcut).font(.callout.monospaced())
            } else if selected {
                Image(systemName: "return").font(.callout.weight(.medium))
                    .accessibilityHidden(true)
            } else if !item.isCommand {
                Text(item.category).font(.callout).lineLimit(1)
            }
        }
        .foregroundStyle(.white.opacity(0.78))
        .padding(.horizontal, 13)
        .padding(.vertical, 7)
        .frame(minHeight: SearchSurfaceLayout.rowHeight)
        .background(selected ? Color.white.opacity(0.15) : .clear,
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(Rectangle())
    }
}
