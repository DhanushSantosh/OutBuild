import SwiftUI

/// Clean editorial SwiftUI Markdown renderer (Apple Notes / Craft / Linear reading rhythm).
struct MarkdownDocumentView: View {
    enum Style { case document, chat }

    let markdown: String
    @AppStorage("dev.outbuild.desktop.readingSize") var readingSize = 15.0
    var style = Style.document
    var onCopyCode: ((String) -> Void)? = nil

    var body: some View {
        MarkdownBlocks(items: Self.items(parseBlocks(markdown), style: style), readingSize: readingSize,
                       style: style, onCopyCode: onCopyCode)
    }

    enum Block: Equatable {
        case heading(level: Int, text: String)
        case paragraph(String)
        case bullet(String, indent: Int = 0)
        case numbered(prefix: String, text: String, indent: Int = 0)
        case task(String, done: Bool, indent: Int = 0)
        case quote(String)
        case code(language: String, content: String)
        case table([[String]])
        case divider

        fileprivate var listKind: Int? {
            switch self {
            case .bullet: 0
            case .numbered: 1
            case .task: 2
            default: nil
            }
        }

        fileprivate var indent: Int {
            switch self {
            case .bullet(_, let indent), .numbered(_, _, let indent), .task(_, _, let indent): indent
            default: 0
            }
        }
    }

    /// A block with its marks already read, so an arriving reply reads each one once.
    struct Item: Equatable {
        let block: Block
        /// One for each piece of text: a table has one per cell.
        let texts: [AttributedString]
        let length: Int
    }

    static func items(_ blocks: [Block], style: Style) -> [Item] {
        blocks.map { item($0, style: style) }
    }

    static func item(_ block: Block, style: Style) -> Item {
        let texts: [AttributedString] = switch block {
        case .heading(_, let text), .paragraph(let text), .bullet(let text, _), .numbered(_, let text, _),
             .task(let text, _, _), .quote(let text): [inline(text, style: style)]
        case .code(_, let content): [AttributedString(content)]
        case .table(let rows): rows.flatMap { $0.map { inline($0, style: style) } }
        case .divider: []
        }
        return Item(block: block, texts: texts, length: max(1, texts.reduce(0) { $0 + $1.characters.count }))
    }

    private static func inline(_ raw: String, style: Style) -> AttributedString {
        guard var text = try? AttributedString(
            markdown: raw,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) else { return AttributedString(raw) }
        if style == .chat {
            for run in text.runs where run.inlinePresentationIntent?.contains(.code) == true {
                text[run.range].backgroundColor = .primary.opacity(0.07)
            }
        }
        return text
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
        var quoting = false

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
            if !trimmed.hasPrefix(">") { quoting = false }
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
            let item = parseItem(line)
            let startsItem = item != nil
            if continuesItem, !startsItem, !trimmed.isEmpty, line.first?.isWhitespace == true {
                switch blocks.last {
                case .bullet(let text, let indent): blocks[blocks.count - 1] = .bullet("\(text) \(trimmed)", indent: indent)
                case .numbered(let prefix, let text, let indent):
                    blocks[blocks.count - 1] = .numbered(prefix: prefix, text: "\(text) \(trimmed)", indent: indent)
                case .task(let text, let done, let indent):
                    blocks[blocks.count - 1] = .task("\(text) \(trimmed)", done: done, indent: indent)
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
                let text = String(trimmed.dropFirst(trimmed == ">" ? 1 : 2))
                if quoting, case .quote(let earlier) = blocks.last {
                    blocks[blocks.count - 1] = .quote(text.isEmpty ? earlier + "\n" : earlier + (earlier.hasSuffix("\n") ? "" : " ") + text)
                } else {
                    blocks.append(.quote(text))
                }
                quoting = true
                continue
            }
            if let item {
                flushParagraph()
                blocks.append(item)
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

    /// A list item, with how deep it sits. Two to four spaces make one level.
    private func parseItem(_ line: String) -> Block? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        let space = line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
        let indent = min((space + 1) / 3, 4)
        if ["- ", "* ", "+ ", "• "].contains(where: trimmed.hasPrefix) {
            let text = trimmed.dropFirst(2).trimmingCharacters(in: .whitespaces)
            for (mark, done) in [("[ ] ", false), ("[x] ", true), ("[X] ", true)] where text.hasPrefix(mark) {
                return .task(String(text.dropFirst(4)), done: done, indent: indent)
            }
            return .bullet(text, indent: indent)
        }
        let number = trimmed.prefix { $0.isNumber }
        let after = trimmed.dropFirst(number.count)
        guard !number.isEmpty, number.count < 5, after.hasPrefix(". ") || after.hasPrefix(") ") else { return nil }
        return .numbered(prefix: "\(number).", text: after.dropFirst(2).trimmingCharacters(in: .whitespaces), indent: indent)
    }
}

/// Blocks with their spacing. `head` is how many letters have appeared so far in a
/// reply that is still arriving, or nil to show everything.
struct MarkdownBlocks: View {
    typealias Item = MarkdownDocumentView.Item
    let items: [Item]
    let readingSize: Double
    var style = MarkdownDocumentView.Style.document
    var head: Double? = nil
    var onCopyCode: ((String) -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(visible.enumerated()), id: \.offset) { index, entry in
                MarkdownBlockView(item: entry.item, readingSize: readingSize, style: style, head: entry.head, onCopyCode: onCopyCode)
                    .equatable()
                    .padding(.top, index == 0 ? 0 : gap(items[index - 1].block, entry.item.block))
            }
        }
        .textSelection(.enabled)
    }

    private var visible: [(item: Item, head: Double?)] {
        guard let head else { return items.map { ($0, nil) } }
        var start = 0.0
        var result: [(Item, Double?)] = []
        for item in items where head > start {
            let length = Double(item.length)
            result.append((item, head >= start + length + AgentReveal.fade ? nil : head - start))
            start += length
        }
        return result
    }

    private func gap(_ above: MarkdownDocumentView.Block, _ block: MarkdownDocumentView.Block) -> CGFloat {
        guard style == .chat else { return 11 }
        if case .heading = block { return 24 }
        if case .heading = above { return 8 }
        return above.listKind != nil && (above.listKind == block.listKind || above.indent != block.indent) ? 8 : 15
    }
}

private struct MarkdownBlockView: View, Equatable {
    let item: MarkdownDocumentView.Item
    let readingSize: Double
    let style: MarkdownDocumentView.Style
    let head: Double?
    let onCopyCode: ((String) -> Void)?
    @State private var copied = false

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.item == b.item && a.readingSize == b.readingSize && a.style == b.style && a.head == b.head
    }

    private var chat: Bool { style == .chat }
    /// Text that is appearing ignores an opacity, so a chat uses the plain colour throughout.
    private var ink: AnyShapeStyle { chat ? AnyShapeStyle(.primary) : AnyShapeStyle(.primary.opacity(0.92)) }
    private var leading: CGFloat { chat ? 5.5 : 4.5 }

    private func prose(_ text: AttributedString, size: Double? = nil, weight: Font.Weight = .regular) -> some View {
        RevealedText(text: text, head: head)
            .font(.system(size: size ?? readingSize, weight: weight))
            .lineSpacing(leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func listItem(indent: Int, @ViewBuilder mark: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            mark().frame(minWidth: 18, alignment: .trailing)
            prose(item.texts[0]).foregroundStyle(ink)
        }
        .padding(.leading, CGFloat(indent) * 24)
    }

    var body: some View {
        switch item.block {
        case .heading(let level, _):
            prose(item.texts[0], size: headingSize(level), weight: .semibold)
                .padding(.top, chat ? 0 : level == 1 ? 12 : 8)
                .padding(.bottom, chat ? 0 : 2)
                .accessibilityAddTraits(.isHeader)

        case .paragraph:
            prose(item.texts[0]).foregroundStyle(ink)

        case .bullet(_, let indent):
            listItem(indent: indent) {
                Text(indent.isMultiple(of: 2) ? "•" : "◦").font(.system(size: readingSize, weight: .semibold)).foregroundStyle(.secondary)
            }

        case .numbered(let prefix, _, let indent):
            listItem(indent: indent) {
                Text(prefix).font(.system(size: readingSize).monospacedDigit()).foregroundStyle(.secondary)
            }

        case .task(_, let done, let indent):
            listItem(indent: indent) {
                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: readingSize - 1))
                    .foregroundStyle(done ? OutBuildTheme.verified : .secondary)
                    .accessibilityLabel(done ? "Done" : "Not done")
            }

        case .quote:
            prose(item.texts[0]).foregroundStyle(.secondary)
                .padding(.leading, 14)
                .overlay(alignment: .leading) { Capsule().fill(.tertiary).frame(width: 2.5) }
                .padding(.vertical, 2)

        case .code(let language, let content):
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(language.isEmpty ? "Code" : language)
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let onCopyCode {
                        Button {
                            onCopyCode(content)
                            copied = true
                        } label: {
                            Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .task(id: copied) {
                            guard copied else { return }
                            try? await Task.sleep(for: .seconds(2))
                            copied = false
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)

                Hairline()

                ScrollView(.horizontal, showsIndicators: false) {
                    RevealedText(text: item.texts[0], head: head)
                        .font(.system(size: 12.5, design: .monospaced))
                        .lineSpacing(3.5)
                        .foregroundStyle(.primary.opacity(0.9))
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .background(OutBuildTheme.subtleFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(OutBuildTheme.hairline, lineWidth: 1)
            )

        case .table(let rows):
            table(rows)

        case .divider:
            Hairline()
                .padding(.vertical, 6)
        }
    }

    /// Cells in reading order, each with where its text starts in the block.
    private func table(_ rows: [[String]]) -> some View {
        var cells = item.texts.makeIterator()
        var start = 0.0
        let placed = rows.map { row in
            row.compactMap { _ in cells.next() }.map { text -> (AttributedString, Double?) in
                defer { start += Double(text.characters.count) }
                return (text, head.map { $0 - start })
            }
        }
        let shown = placed.prefix { ($0.first?.1 ?? 1) > 0 }
        return Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 20, verticalSpacing: 0) {
            ForEach(Array(shown.enumerated()), id: \.offset) { index, row in
                GridRow {
                    ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                        RevealedText(text: cell.0, head: cell.1, holdsPlace: true)
                            .font(.system(size: readingSize - 1.5, weight: index == 0 ? .semibold : .regular))
                            .lineSpacing(3)
                            .foregroundStyle(index == 0 && chat ? AnyShapeStyle(.secondary) : ink)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.vertical, chat ? 8 : 4)
                    }
                }
                if index < shown.count - 1 { Hairline().gridCellUnsizedAxes(.horizontal) }
            }
        }
        .padding(.horizontal, chat ? 12 : 0)
        .padding(.vertical, chat ? 2 : 4)
        .overlay {
            if chat {
                RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(OutBuildTheme.hairline, lineWidth: 1)
            }
        }
    }

    private func headingSize(_ level: Int) -> Double {
        switch level {
        case 1: 20
        case 2: chat ? 18 : 16.5
        case 3: chat ? 16 : 14.5
        default: readingSize
        }
    }
}

/// Text whose newest letters fade in. Whole words take their place at once, so a
/// word never jumps to the next line while it appears.
private struct RevealedText: View {
    let text: AttributedString
    let head: Double?
    /// Takes its full width from the start, so a table's columns keep still.
    var holdsPlace = false

    var body: some View {
        if let head {
            Text(holdsPlace ? text : Self.words(text, upTo: Int(max(head, 0)))).textRenderer(FadingLetters(head: head))
                .accessibilityLabel(String(text.characters))
        } else {
            Text(text)
        }
    }

    static func words(_ text: AttributedString, upTo count: Int) -> AttributedString {
        let letters = text.characters
        guard var end = letters.index(letters.startIndex, offsetBy: count, limitedBy: letters.endIndex) else { return text }
        while end < letters.endIndex, !letters[end].isWhitespace { end = letters.index(after: end) }
        return AttributedString(text[letters.startIndex..<end])
    }
}

private struct FadingLetters: TextRenderer {
    let head: Double

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        var index = 0.0
        for line in layout {
            let length = Double(line.reduce(0) { $0 + $1.count })
            if head >= index + length + AgentReveal.fade {
                context.draw(line)
                index += length
                continue
            }
            for run in line {
                for letter in run {
                    let strength = min((head - index) / AgentReveal.fade, 1)
                    index += 1
                    guard strength > 0 else { continue }
                    var faded = context
                    faded.opacity = strength
                    faded.draw(letter)
                }
            }
        }
    }
}
