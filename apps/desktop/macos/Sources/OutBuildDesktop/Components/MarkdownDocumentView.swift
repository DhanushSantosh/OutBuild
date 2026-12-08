import SwiftUI

/// Clean native macOS editorial Markdown renderer for governed documents & message bodies.
/// Renders headings, fenced code blocks (with 1-click copy), bullet lists, quotes, and inline Markdown cleanly.
struct MarkdownDocumentView: View {
    let source: String
    var onCopy: ((String, String) -> Void)? = nil

    private enum Block: Identifiable {
        case heading(id: Int, level: Int, text: String)
        case paragraph(id: Int, text: String)
        case bullet(id: Int, text: String)
        case quote(id: Int, text: String)
        case code(id: Int, language: String, content: String)
        case rule(id: Int)

        var id: Int {
            switch self {
            case .heading(let id, _, _),
                 .paragraph(let id, _),
                 .bullet(let id, _),
                 .quote(let id, _),
                 .code(let id, _, _),
                 .rule(let id):
                return id
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(parseBlocks(source)) { block in
                switch block {
                case .heading(_, let level, let text):
                    Text(inlineMarkdown(text))
                        .font(headingFont(level))
                        .foregroundStyle(.primary)
                        .padding(.top, level == 1 ? 8 : 12)
                        .textSelection(.enabled)

                case .paragraph(_, let text):
                    Text(inlineMarkdown(text))
                        .font(.system(size: 13.5))
                        .lineSpacing(4.5)
                        .foregroundStyle(.primary.opacity(0.9))
                        .textSelection(.enabled)

                case .bullet(_, let text):
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("•")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(OutBuildTheme.signal)
                        Text(inlineMarkdown(text))
                            .font(.system(size: 13.5))
                            .lineSpacing(4)
                            .foregroundStyle(.primary.opacity(0.9))
                            .textSelection(.enabled)
                    }
                    .padding(.leading, 4)

                case .quote(_, let text):
                    HStack(alignment: .top, spacing: 10) {
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(OutBuildTheme.signal.opacity(0.6))
                            .frame(width: 2.5)
                        Text(inlineMarkdown(text))
                            .font(.system(size: 13))
                            .lineSpacing(4)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    .padding(.vertical, 4)

                case .code(_, let language, let content):
                    VStack(alignment: .leading, spacing: 0) {
                        HStack {
                            Text(language.isEmpty ? "code" : language)
                                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(.secondary)
                            Spacer()
                            if let onCopy {
                                Button {
                                    onCopy(content, "code snippet")
                                } label: {
                                    Label("Copy", systemImage: "doc.on.doc")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(OutBuildTheme.subtleFill)

                        Divider().overlay(OutBuildTheme.hairline)

                        ScrollView(.horizontal, showsIndicators: false) {
                            Text(content)
                                .font(.system(size: 12, design: .monospaced))
                                .lineSpacing(3.5)
                                .foregroundStyle(.primary.opacity(0.92))
                                .textSelection(.enabled)
                                .padding(12)
                        }
                    }
                    .background(OutBuildTheme.listCanvas, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(OutBuildTheme.hairline, lineWidth: 0.75)
                    )
                    .padding(.vertical, 4)

                case .rule:
                    Divider()
                        .overlay(OutBuildTheme.hairline)
                        .padding(.vertical, 6)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func headingFont(_ level: Int) -> Font {
        switch level {
        case 1: return .system(size: 20, weight: .semibold)
        case 2: return .system(size: 16, weight: .semibold)
        default: return .system(size: 14, weight: .semibold)
        }
    }

    private func inlineMarkdown(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
    }

    private func parseBlocks(_ text: String) -> [Block] {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var result: [Block] = []
        var nextID = 0
        var inCode = false
        var codeLang = ""
        var codeLines: [String] = []
        var paraLines: [String] = []

        func flushParagraph() {
            let joined = paraLines.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty {
                result.append(.paragraph(id: nextID, text: joined))
                nextID += 1
            }
            paraLines.removeAll()
        }

        for raw in lines {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)

            if trimmed.hasPrefix("```") {
                if inCode {
                    result.append(.code(id: nextID, language: codeLang, content: codeLines.joined(separator: "\n")))
                    nextID += 1
                    codeLines.removeAll()
                    codeLang = ""
                    inCode = false
                } else {
                    flushParagraph()
                    codeLang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                    inCode = true
                }
                continue
            }

            if inCode {
                codeLines.append(raw)
                continue
            }

            if trimmed.isEmpty {
                flushParagraph()
                continue
            }

            if trimmed == "---" || trimmed == "***" {
                flushParagraph()
                result.append(.rule(id: nextID))
                nextID += 1
                continue
            }

            if trimmed.hasPrefix("### ") {
                flushParagraph()
                result.append(.heading(id: nextID, level: 3, text: String(trimmed.dropFirst(4))))
                nextID += 1
                continue
            }
            if trimmed.hasPrefix("## ") {
                flushParagraph()
                result.append(.heading(id: nextID, level: 2, text: String(trimmed.dropFirst(3))))
                nextID += 1
                continue
            }
            if trimmed.hasPrefix("# ") {
                flushParagraph()
                result.append(.heading(id: nextID, level: 1, text: String(trimmed.dropFirst(2))))
                nextID += 1
                continue
            }

            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                flushParagraph()
                result.append(.bullet(id: nextID, text: String(trimmed.dropFirst(2))))
                nextID += 1
                continue
            }

            if trimmed.hasPrefix("> ") {
                flushParagraph()
                result.append(.quote(id: nextID, text: String(trimmed.dropFirst(2))))
                nextID += 1
                continue
            }

            paraLines.append(trimmed)
        }

        if inCode && !codeLines.isEmpty {
            result.append(.code(id: nextID, language: codeLang, content: codeLines.joined(separator: "\n")))
        }
        flushParagraph()
        return result
    }
}
