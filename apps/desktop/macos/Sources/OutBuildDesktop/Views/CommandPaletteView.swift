import SwiftUI

/// Raycast-benchmarked floating Liquid Glass Command Palette (`⌘K`).
/// 640×430 translucent surface, single-line 36pt rows, and a 2-cluster bottom keyboard footer.
struct CommandPaletteView: View {
    @ObservedObject var workspace: Workspace
    @Binding var isPresented: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    @State private var query = ""
    @State private var selectedIndex = 0
    @FocusState private var searchFocused: Bool

    private var filteredItems: [CommandPaletteItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let all = workspace.commandPaletteItems
        guard !q.isEmpty else { return Array(all.prefix(16)) }
        return all.filter {
            $0.title.localizedCaseInsensitiveContains(q)
                || $0.subtitle.localizedCaseInsensitiveContains(q)
                || $0.category.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.22)
                .ignoresSafeArea()
                .onTapGesture { dismiss() }

            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    OutwardFrameMark(size: 18, showTile: false)
                    TextField("Search commands, work, documents, agents…", text: $query)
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

                Divider().overlay(OutBuildTheme.hairline)

                if filteredItems.isEmpty {
                    VStack(spacing: 6) {
                        Text("No matching commands")
                            .font(.system(size: 13.5, weight: .medium))
                        Text("Try searching for a section, task, agent, or action.")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 52)
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 2) {
                                ForEach(Array(filteredItems.enumerated()), id: \.element.id) { index, item in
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
                            if filteredItems.indices.contains(idx) {
                                proxy.scrollTo(filteredItems[idx].id, anchor: .center)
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
                        footerHint("Run", key: "↵")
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
        .onAppear {
            selectedIndex = 0
            searchFocused = true
        }
        .onChange(of: query) { _, _ in selectedIndex = 0 }
        .onKeyPress(.upArrow) {
            if !filteredItems.isEmpty {
                selectedIndex = max(0, selectedIndex - 1)
            }
            return .handled
        }
        .onKeyPress(.downArrow) {
            if !filteredItems.isEmpty {
                selectedIndex = min(filteredItems.count - 1, selectedIndex + 1)
            }
            return .handled
        }
        .onKeyPress(.escape) {
            dismiss()
            return .handled
        }
    }

    private func paletteRow(_ item: CommandPaletteItem, selected: Bool) -> some View {
        HStack(spacing: 11) {
            Image(systemName: item.icon)
                .font(.system(size: 13))
                .foregroundStyle(selected ? OutBuildTheme.signal : .secondary)
                .frame(width: 20)

            Text(item.title)
                .font(.system(size: 13, weight: selected ? .medium : .regular))
                .foregroundStyle(.primary)
                .lineLimit(1)

            Text(item.subtitle)
                .font(.system(size: 12))
                .foregroundStyle(.tertiary)
                .lineLimit(1)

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
        guard filteredItems.indices.contains(selectedIndex) else { return }
        execute(filteredItems[selectedIndex])
    }

    private func execute(_ item: CommandPaletteItem) {
        dismiss()
        workspace.jump(to: item.destination)
    }

    private func dismiss() {
        isPresented = false
    }
}
