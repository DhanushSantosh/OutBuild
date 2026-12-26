import SwiftUI

/// Clean editorial SwiftUI Markdown renderer (Apple Notes / Craft / Linear reading rhythm).
struct MarkdownDocumentView: View {
    let markdown: String
    @AppStorage("dev.outbuild.desktop.readingSize") var readingSize = 15.0
    var onCopyCode: ((String) -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            ForEach(Array(parseBlocks(markdown).enumerated()), id: \.offset) { _, block in
                blockView(block)
            }
        }
        .textSelection(.enabled)
    }

    enum Block: Equatable {
        case heading(level: Int, text: String)
        case paragraph(String)
        case bullet(String)
        case numbered(prefix: String, text: String)
        case quote(String)
        case code(language: String, content: String)
        case table([[String]])
        case divider
    }

    @ViewBuilder
    private func blockView(_ block: Block) -> some View {
        switch block {
        case .heading(let level, let text):
            inlineText(text)
                .font(headingFont(level))
                .foregroundStyle(.primary)
                .padding(.top, level == 1 ? 12 : 8)
                .padding(.bottom, 2)

        case .paragraph(let text):
            inlineText(text)
                .font(.system(size: readingSize))
                .lineSpacing(4.5)
                .foregroundStyle(.primary.opacity(0.92))

        case .bullet(let text):
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Text("•")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.tertiary)
                inlineText(text)
                    .font(.system(size: readingSize))
                    .lineSpacing(4)
                    .foregroundStyle(.primary.opacity(0.92))
            }
            .padding(.leading, 4)

        case .numbered(let prefix, let text):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(prefix)
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 20, alignment: .trailing)
                inlineText(text)
                    .font(.system(size: readingSize))
                    .lineSpacing(4)
                    .foregroundStyle(.primary.opacity(0.92))
            }

        case .quote(let text):
            HStack(spacing: 12) {
                Capsule()
                    .fill(OutBuildTheme.hairline)
                    .frame(width: 2.5)
                inlineText(text)
                    .font(.system(size: readingSize))
                    .lineSpacing(4)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 2)

        case .code(let language, let content):
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(language.isEmpty ? "Code" : language)
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(.tertiary)
                    Spacer()
                    if let onCopyCode {
                        Button {
                            onCopyCode(content)
                        } label: {
                            Label("Copy", systemImage: "doc.on.doc")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)

                Hairline()

                ScrollView(.horizontal, showsIndicators: false) {
                    Text(content)
                        .font(.system(size: 12, design: .monospaced))
                        .lineSpacing(3.5)
                        .foregroundStyle(.primary.opacity(0.9))
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .background(OutBuildTheme.subtleFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(OutBuildTheme.hairline, lineWidth: 1)
            )

        case .table(let rows):
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 20, verticalSpacing: 8) {
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                            inlineText(cell)
                                .font(.system(size: readingSize - 1.5, weight: index == 0 ? .semibold : .regular))
                                .foregroundStyle(.primary.opacity(0.92))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if index < rows.count - 1 { Hairline().gridCellUnsizedAxes(.horizontal) }
                }
            }
            .padding(.vertical, 4)

        case .divider:
            Hairline()
                .padding(.vertical, 6)
        }
    }

    private func headingFont(_ level: Int) -> Font {
        switch level {
        case 1: return .system(size: 20, weight: .semibold)
        case 2: return .system(size: 16.5, weight: .semibold)
        case 3: return .system(size: 14.5, weight: .semibold)
        default: return .system(size: readingSize, weight: .semibold)
        }
    }

    private func inlineText(_ raw: String) -> Text {
        if let attributed = try? AttributedString(
            markdown: raw,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            return Text(attributed)
        }
        return Text(raw)
    }

    func parseBlocks(_ source: String) -> [Block] {
        let lines = source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var blocks: [Block] = []
        var paragraphBuffer: [String] = []
        var inCode = false
        var codeLang = ""
        var codeBuffer: [String] = []
        var tableBuffer: [String] = []
        var continuesItem = false

        func flushTable() {
            guard !tableBuffer.isEmpty else { return }
            let rows = tableBuffer.map(Self.tableCells)
            if rows.count > 1, rows[1].allSatisfy({ !$0.isEmpty && $0.allSatisfy { ":-".contains($0) } }) {
                blocks.append(.table([rows[0]] + rows.dropFirst(2)))
            } else {
                blocks.append(.paragraph(tableBuffer.joined(separator: " ")))
            }
            tableBuffer.removeAll()
        }

        func flushParagraph() {
            let joined = paragraphBuffer.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty { blocks.append(.paragraph(joined)) }
            paragraphBuffer.removeAll()
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                flushTable()
                continuesItem = false
                if inCode {
                    blocks.append(.code(language: codeLang, content: codeBuffer.joined(separator: "\n")))
                    codeBuffer.removeAll()
                    codeLang = ""
                    inCode = false
                } else {
                    flushParagraph()
                    inCode = true
                    codeLang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                }
                continue
            }
            if inCode {
                codeBuffer.append(line)
                continue
            }
            if trimmed.hasPrefix("|") {
                flushParagraph()
                tableBuffer.append(trimmed)
                continuesItem = false
                continue
            }
            flushTable()
            // An indented line right below a list item is the rest of it.
            let startsItem = trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("• ") || parseNumbered(trimmed) != nil
            if continuesItem, !startsItem, !trimmed.isEmpty, line.first?.isWhitespace == true {
                switch blocks.last {
                case .bullet(let text): blocks[blocks.count - 1] = .bullet("\(text) \(trimmed)")
                case .numbered(let prefix, let text): blocks[blocks.count - 1] = .numbered(prefix: prefix, text: "\(text) \(trimmed)")
                default: break
                }
                continue
            }
            continuesItem = startsItem
            if trimmed.isEmpty {
                flushParagraph()
                continue
            }
            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                flushParagraph()
                blocks.append(.divider)
                continue
            }
            if let heading = parseHeading(trimmed) {
                flushParagraph()
                blocks.append(heading)
                continue
            }
            if trimmed.hasPrefix("> ") || trimmed == ">" {
                flushParagraph()
                blocks.append(.quote(String(trimmed.dropFirst(trimmed == ">" ? 1 : 2))))
                continue
            }
            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("• ") {
                flushParagraph()
                blocks.append(.bullet(String(trimmed.dropFirst(2))))
                continue
            }
            if let numbered = parseNumbered(trimmed) {
                flushParagraph()
                blocks.append(numbered)
                continue
            }
            paragraphBuffer.append(trimmed)
        }

        if inCode {
            blocks.append(.code(language: codeLang, content: codeBuffer.joined(separator: "\n")))
        } else {
            flushTable()
            flushParagraph()
        }
        return blocks
    }

    /// `\\|` is a pipe inside a cell.
    private static func tableCells(_ line: String) -> [String] {
        var cells = line.replacingOccurrences(of: "\\|", with: "\u{0}").components(separatedBy: "|")
        cells.removeFirst()
        if cells.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { cells.removeLast() }
        return cells.map { $0.replacingOccurrences(of: "\u{0}", with: "|").trimmingCharacters(in: .whitespaces) }
    }

    private func parseHeading(_ line: String) -> Block? {
        var hashes = 0
        for ch in line {
            if ch == "#" { hashes += 1 } else { break }
        }
        guard hashes >= 1 && hashes <= 6 else { return nil }
        let rest = line.dropFirst(hashes)
        guard rest.first == " " else { return nil }
        return .heading(level: hashes, text: rest.trimmingCharacters(in: .whitespaces))
    }

    private func parseNumbered(_ line: String) -> Block? {
        guard let dotIdx = line.firstIndex(of: ".") else { return nil }
        let prefix = line[..<dotIdx]
        guard !prefix.isEmpty, prefix.allSatisfy(\.isNumber) else { return nil }
        let after = line.index(after: dotIdx)
        guard after < line.endIndex, line[after] == " " else { return nil }
        return .numbered(prefix: "\(prefix).", text: String(line[line.index(after: after)...]).trimmingCharacters(in: .whitespaces))
    }
}
