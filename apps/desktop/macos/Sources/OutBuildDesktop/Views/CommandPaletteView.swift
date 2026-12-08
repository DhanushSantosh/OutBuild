import SwiftUI

/// Raycast / Linear-inspired floating Liquid Glass Command Palette (⌘K).
struct CommandPaletteView: View {
    @ObservedObject var workspace: Workspace
    @Binding var isPresented: Bool

    @State private var query = ""
    @State private var selectedIndex = 0
    @FocusState private var searchFocused: Bool

    private var matches: [CommandPaletteItem] {
        let all = workspace.commandPaletteItems
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return Array(all.prefix(12)) }
        return Array(
            all.filter {
                $0.title.localizedCaseInsensitiveContains(q)
                    || $0.subtitle.localizedCaseInsensitiveContains(q)
                    || $0.category.localizedCaseInsensitiveContains(q)
            }.prefix(12)
        )
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.28)
                .ignoresSafeArea()
                .onTapGesture { close() }

            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.secondary)

                    TextField("Jump to action, task, document, agent, or command…", text: $query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 15))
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
                    }

                    Text("ESC")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(OutBuildTheme.subtleFill, in: RoundedRectangle(cornerRadius: 4))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 13)

                Divider().overlay(OutBuildTheme.hairline)

                if matches.isEmpty {
                    VStack(spacing: 6) {
                        Text("No matching items")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.secondary)
                        Text("Try searching a task title, document ID, agent name, or command.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.tertiary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 32)
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(spacing: 2) {
                                ForEach(Array(matches.enumerated()), id: \.element.id) { idx, item in
                                    paletteRow(item, isSelected: idx == selectedIndex)
                                        .id(idx)
                                        .onTapGesture {
                                            execute(item)
                                        }
                                }
                            }
                            .padding(8)
                        }
                        .frame(maxHeight: 340)
                        .onChange(of: selectedIndex) { _, newValue in
                            withAnimation(.easeOut(duration: 0.12)) {
                                proxy.scrollTo(newValue, anchor: .center)
                            }
                        }
                    }
                }
            }
            .frame(width: 560)
            .outbuildGlassPanel(cornerRadius: 18)
            .shadow(color: .black.opacity(0.32), radius: 34, y: 16)
            .padding(.bottom, 60)
            .onKeyPress(.upArrow) {
                if !matches.isEmpty {
                    selectedIndex = (selectedIndex - 1 + matches.count) % matches.count
                }
                return .handled
            }
            .onKeyPress(.downArrow) {
                if !matches.isEmpty {
                    selectedIndex = (selectedIndex + 1) % matches.count
                }
                return .handled
            }
            .onKeyPress(.escape) {
                close()
                return .handled
            }
            .onChange(of: query) { _, _ in
                selectedIndex = 0
            }
            .onAppear {
                selectedIndex = 0
                searchFocused = true
            }
        }
    }

    private func paletteRow(_ item: CommandPaletteItem, isSelected: Bool) -> some View {
        HStack(spacing: 11) {
            Image(systemName: item.icon)
                .font(.system(size: 13))
                .foregroundStyle(isSelected ? OutBuildTheme.signal : .secondary)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 1.5) {
                Text(item.title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(item.subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            Text(item.category.uppercased())
                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                .foregroundStyle(.tertiary)

            if let shortcut = item.shortcut {
                Text(shortcut)
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(OutBuildTheme.subtleFill, in: RoundedRectangle(cornerRadius: 4))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7.5)
        .background(
            isSelected ? OutBuildTheme.selectionFill : Color.clear,
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .contentShape(Rectangle())
    }

    private func executeSelected() {
        guard matches.indices.contains(selectedIndex) else { return }
        execute(matches[selectedIndex])
    }

    private func execute(_ item: CommandPaletteItem) {
        close()
        workspace.jump(to: item.destination)
    }

    private func close() {
        withAnimation(.easeOut(duration: 0.14)) {
            isPresented = false
        }
    }
}
