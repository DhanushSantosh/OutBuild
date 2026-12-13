import SwiftUI

/// Global search for workspace items and the installed CLI catalog.
struct CommandPaletteView: View {
    @ObservedObject var workspace: Workspace
    @Binding var isPresented: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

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
        let exactCLI = commands.filter {
            $0.title.caseInsensitiveCompare(searchText) == .orderedSame ||
                $0.title.caseInsensitiveCompare("outbuild \(searchText)") == .orderedSame
        }
        let exactIDs = Set(exactCLI.map(\.id))
        let otherCLI = commands.filter { !exactIDs.contains($0.id) }
        if scope == .cli { return exactCLI + otherCLI }

        let projectItems = workspace.commandPaletteItems
        if terms.isEmpty { return Array(projectItems.prefix(12)) + Array(commands.prefix(4)) }

        let workspaceMatches = projectItems.filter { item in
            terms.allSatisfy { term in
                [item.title, item.subtitle, item.category].contains { $0.localizedCaseInsensitiveContains(term) }
            }
        }
        return exactCLI + workspaceMatches + otherCLI
    }

    var body: some View {
        let results = filteredItems
        ZStack {
            Color.black.opacity(0.22)
                .ignoresSafeArea()
                .onTapGesture { dismiss() }

            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    OutwardFrameMark(size: 18, showTile: false)
                    TextField(
                        workspace.globalSearchScope == .currentView ? "Filter current view…" : "Search OutBuild…",
                        text: $query
                    )
                        .textFieldStyle(.plain)
                        .font(.system(size: 15.5))
                        .focused($searchFocused)
                        .onSubmit { executeSelected() }

                    if !query.isEmpty {
                        Button {
                            query = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear Search")
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 15)

                Picker("Search Scope", selection: $workspace.globalSearchScope) {
                    ForEach(GlobalSearchScope.allCases.filter { $0 != .currentView || workspace.canFilterCurrentView }, id: \.self) { scope in
                        Text(scope.rawValue).tag(scope)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(.horizontal, 16)
                .padding(.bottom, 10)

                Divider().overlay(OutBuildTheme.hairline)

                if results.isEmpty {
                    emptyResults
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 2) {
                                ForEach(Array(results.enumerated()), id: \.element.id) { index, item in
                                    Button { execute(item) } label: {
                                        paletteRow(item, selected: index == selectedIndex)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel(item.title)
                                    .accessibilityHint(item.subtitle)
                                    .accessibilityAddTraits(index == selectedIndex ? .isSelected : [])
                                    .id(item.id)
                                }
                            }
                            .padding(8)
                        }
                        .frame(maxHeight: 330)
                        .onChange(of: selectedIndex) { _, idx in
                            if results.indices.contains(idx) {
                                proxy.scrollTo(results[idx].id, anchor: .center)
                            }
                        }
                    }
                }

                Divider().overlay(OutBuildTheme.hairline)

                // Raycast-style 2-cluster minimal bottom bar
                HStack {
                    HStack(spacing: 6) {
                        Image(systemName: "command")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                        Text(workspace.project?.lastPathComponent ?? "OutBuild")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    HStack(spacing: 14) {
                        footerHint("Select", key: "↵")
                        footerHint("Navigate", key: "↑↓")
                        footerHint("Close", key: "esc")
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
            .frame(width: 640)
            .background {
                let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
                if reduceTransparency {
                    shape.fill(OutBuildTheme.windowCanvas)
                } else {
                    shape.fill(.ultraThickMaterial)
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(Color.primary.opacity(contrast == .increased ? 0.45 : 0.14), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.32), radius: 36, y: 18)
            .padding(.bottom, 70)
        }
        .task { await loadCatalog() }
        .onAppear {
            if workspace.globalSearchScope == .currentView { query = workspace.searchQuery }
            selectedIndex = 0
            searchFocused = true
        }
        .onChange(of: workspace.globalSearchScope) {
            selectedIndex = 0
            searchFocused = true
        }
        .onChange(of: query) { _, _ in selectedIndex = 0 }
        .onKeyPress(.upArrow) {
            if !results.isEmpty {
                selectedIndex = max(0, selectedIndex - 1)
            }
            return .handled
        }
        .onKeyPress(.downArrow) {
            if !results.isEmpty {
                selectedIndex = min(results.count - 1, selectedIndex + 1)
            }
            return .handled
        }
        .onExitCommand { dismiss() }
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
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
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

    private func paletteRow(_ item: CommandPaletteItem, selected: Bool) -> some View {
        HStack(spacing: 11) {
            if case .agent(let actor) = item.destination {
                ProviderMark(actor: actor, size: 20)
            } else {
                Image(systemName: item.icon)
                    .font(.system(size: 13))
                    .foregroundStyle(selected ? OutBuildTheme.signal : .secondary)
                    .frame(width: 20)
            }

            Text(item.title)
                .font(.system(size: 13, weight: selected ? .medium : .regular))
                .foregroundStyle(.primary)
                .lineLimit(2).help(item.title)

            Text(item.subtitle)
                .font(.system(size: 12))
                .foregroundStyle(.tertiary)
                .lineLimit(1).help(item.subtitle)

            Spacer(minLength: 8)

            if let shortcut = item.shortcut {
                Text(shortcut)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
            } else {
                Text(item.category)
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 36)
        .background(
            selected ? OutBuildTheme.selectionFill : Color.clear,
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .contentShape(Rectangle())
    }

    private func footerHint(_ label: String, key: String) -> some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Text(key)
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(OutBuildTheme.subtleFill, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
        }
    }

    private func executeSelected() {
        let results = filteredItems
        guard results.indices.contains(selectedIndex) else { return }
        execute(results[selectedIndex])
    }

    private func execute(_ item: CommandPaletteItem) {
        dismiss()
        workspace.jump(to: item.destination)
    }

    private func dismiss() {
        isPresented = false
    }
}
