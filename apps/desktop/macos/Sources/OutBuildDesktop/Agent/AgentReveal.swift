import Foundation

/// How much of an arriving reply is on screen. Text comes from the provider in
/// bursts; this lets it out at an even pace that speeds up and slows down gently.
@MainActor
final class AgentReveal {
    /// Letters that are still fading in behind the newest one.
    nonisolated static let fade = 18.0

    private(set) var shown = 0.0
    private var speed = 0.0
    private var last: Date?

    /// Call once per frame with the length of everything received so far.
    func advance(to now: Date, length: Int, complete: Bool) -> Double {
        let goal = Double(length) + (complete ? Self.fade : 0)
        let passed = last.map(now.timeIntervalSince) ?? 1 / 60
        last = max(last ?? now, now)
        guard passed > 0 else { return shown }
        // Nobody was watching, so there is nothing to animate.
        guard passed < 1 else {
            shown = max(shown, goal)
            return shown
        }
        let left = max(goal - shown, 0)
        let wanted = min(max(left / 0.6, 24), max(600, left / 3))
        speed += (wanted - speed) * min(1, passed * 6)
        shown = max(shown, min(goal, shown + speed * passed))
        return shown
    }

    func isFinished(length: Int, complete: Bool) -> Bool {
        complete && shown >= Double(length) + Self.fade
    }
}

/// Markdown that is still arriving ends in half-written marks. This closes them or
/// holds them back, so a reader never sees `**` or the address inside a link.
enum PartialMarkdown {
    static func settled(_ text: String) -> String {
        let fences = text.components(separatedBy: "\n").filter { $0.trimmingCharacters(in: .whitespaces).hasPrefix("```") }.count
        guard fences.isMultiple(of: 2) else { return text }
        var lines = text.components(separatedBy: "\n")
        var line = lines.removeLast()
        let bare = line.trimmingCharacters(in: .whitespaces)

        if bare.hasPrefix("|") {
            // A table is readable from its second row, one finished row at a time.
            line = ""
        } else if bare.range(of: #"^(#{1,6}|[-*+>•]|\d+[.)]?|`{1,2}|-{1,3}|[-*+] \[[ xX]?\]?)$"#, options: .regularExpression) != nil {
            line = ""
        } else {
            if let open = line.range(of: #"!?\[[^\]]*(\](\([^)]*)?)?$"#, options: .regularExpression) {
                line.removeSubrange(open)
            }
            while line.hasSuffix("*") || line.hasSuffix("~"), !closesMark(line) { line.removeLast() }
            if !(line.components(separatedBy: "`").count - 1).isMultiple(of: 2) { line = closing(line, "`") }
            if !(line.components(separatedBy: "**").count - 1).isMultiple(of: 2) { line = closing(line, "**") }
        }
        let rows = lines.reversed().prefix { $0.trimmingCharacters(in: .whitespaces).hasPrefix("|") }.count
        if rows > 0, rows < 2 || bare.isEmpty && rows < 3 { lines.removeLast(rows) }
        return (lines + [line]).joined(separator: "\n")
    }

    /// Whether the stars at the end finish something instead of starting it.
    private static func closesMark(_ line: String) -> Bool {
        line.hasSuffix("**") && (line.components(separatedBy: "**").count - 1).isMultiple(of: 2)
            || line.hasSuffix("~~") && (line.components(separatedBy: "~~").count - 1).isMultiple(of: 2)
            || !line.hasSuffix("**") && !line.hasSuffix("~~") && (line.filter { $0 == "*" }.count).isMultiple(of: 2)
    }

    private static func closing(_ line: String, _ mark: String) -> String {
        // A mark with nothing after it, or a space, would show as itself.
        var line = line
        while line.last == " " { line.removeLast() }
        return line.hasSuffix(mark) ? String(line.dropLast(mark.count)) : line + mark
    }
}
