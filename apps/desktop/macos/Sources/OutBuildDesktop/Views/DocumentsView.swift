import SwiftUI

struct DocumentsView: View {
    @ObservedObject var workspace: Workspace

    private var docs: [GovernedDocument] {
        let q = workspace.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return workspace.allDocuments }
        return workspace.allDocuments.filter {
            $0.title.localizedCaseInsensitiveContains(q)
                || $0.id.localizedCaseInsensitiveContains(q)
                || $0.cleanBody.localizedCaseInsensitiveContains(q)
        }
    }

    private var selectedDoc: GovernedDocument? {
        if let id = workspace.selectedDocumentID, let found = docs.first(where: { $0.id == id }) {
            return found
        }
        return docs.first
    }

    var body: some View {
        HSplitView {
            listPane
                .frame(minWidth: 260, idealWidth: 310, maxWidth: 400)

            detailPane
                .frame(minWidth: 440, maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(OutBuildTheme.readingCanvas)
    }

    private var listPane: some View {
        VStack(spacing: 0) {
            HStack {
                Text("GOVERNED DOCUMENTS")
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .tracking(0.9)
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(docs.count)")
                    .font(.system(size: 11, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            Divider().overlay(OutBuildTheme.hairline)

            if docs.isEmpty {
                ContentUnavailableView(
                    "No governed documents",
                    systemImage: "doc.text",
                    description: Text("Project specs, handoffs, and design records appear here.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(docs) { doc in
                            docRow(doc, selected: selectedDoc?.id == doc.id)
                        }
                    }
                    .padding(8)
                }
                .outbuildScrollEdge()
            }
        }
        .background(OutBuildTheme.listCanvas)
    }

    private func docRow(_ doc: GovernedDocument, selected: Bool) -> some View {
        Button {
            workspace.selectedDocumentID = doc.id
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(doc.title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Spacer()
                }
                HStack(spacing: 6) {
                    Text(doc.id)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    if let v = doc.version {
                        Text("v\(v)")
                            .font(.system(size: 10, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(.tertiary)
                    }
                    Text(OutBuildDates.relative(doc.updatedDate))
                        .font(.system(size: 10, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                selected ? OutBuildTheme.selectionFill : Color.clear,
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var detailPane: some View {
        if let doc = selectedDoc {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            ScopeChip(text: doc.id, icon: "doc.text", tint: OutBuildTheme.signal)
                            if let v = doc.version {
                                ScopeChip(text: "v\(v)")
                            }
                            if let seq = doc.updated_sequence ?? doc.created_sequence {
                                ScopeChip(text: "seq #\(seq)")
                            }
                            Spacer()
                            Button {
                                workspace.copyToClipboard(doc.cleanBody, label: doc.title)
                            } label: {
                                Label("Copy Markdown", systemImage: "doc.on.doc")
                                    .font(.system(size: 11.5))
                            }
                            .outbuildGlassButton(prominent: false)
                            .controlSize(.small)
                        }

                        Text(doc.title)
                            .font(.system(size: 24, weight: .semibold))
                            .textSelection(.enabled)

                        HStack(spacing: 10) {
                            if let author = doc.author {
                                Label(author, systemImage: "person.crop.circle")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                            }
                            if let updated = doc.updatedDate {
                                Text("·")
                                    .foregroundStyle(.tertiary)
                                Text("Updated \(updated.formatted(date: .abbreviated, time: .shortened))")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    if !doc.tagList.isEmpty {
                        ChipFlowLayout(spacing: 6) {
                            ForEach(doc.tagList, id: \.self) { tag in
                                ScopeChip(text: "#\(tag)")
                            }
                        }
                    }

                    Divider().overlay(OutBuildTheme.hairline)

                    MarkdownDocumentView(source: doc.cleanBody, onCopy: workspace.copyToClipboard)
                }
                .frame(maxWidth: 720, alignment: .leading)
                .padding(.horizontal, 34)
                .padding(.vertical, 28)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(OutBuildTheme.readingCanvas)
            .outbuildScrollEdge()
        } else {
            ContentUnavailableView(
                "Select a document",
                systemImage: "doc.text",
                description: Text("Read governed project specs, architecture records, and handoffs.")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(OutBuildTheme.readingCanvas)
        }
    }
}
