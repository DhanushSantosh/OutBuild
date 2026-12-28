import Foundation

/// The CLI words its advice for a terminal: "run `outbuild project upgrade`".
/// This names the matching control in the app instead. Most of that advice
/// shares one general error code, so it is matched by phrase. A message without
/// a match is shown as the CLI wrote it.
enum AppWording {
    private static let phrases: [(NSRegularExpression, String)] = [
        ("run `outbuild project upgrade --yes` after reviewing `outbuild project upgrade plan`",
         "choose Upgrade Projects… in Settings → Integrations"),
        ("run `outbuild project upgrade(?: plan)?`(?: again| for that project)?",
         "choose Upgrade Projects… in Settings → Integrations"),
        ("run `outbuild agent elevate-key`", "set up your elevated key under Agents"),
        ("run `outbuild skill install`", "install them under Skills"),
        ("with `outbuild provider add [^`]+`", "under Providers"),
        ("revoke it first with `outbuild agent grant --revoke [^`]+`", "withdraw it under Agents first"),
        ("withdraws it with `outbuild agent grant --revoke [^`]+`", "withdraws it under Agents"),
        ("with `outbuild agent activate`", "under Agents"),
        ("request one with outbuild approval request --action \\S+,", "request one for that action under Approvals,"),
        ("request a fresh approval with a new ID: outbuild approval request --id <new-id> --action (\\S+),",
         "request a new one for $1 under Approvals,"),
        ("; the limit applies however the body is supplied, including --body-file\\.", "."),
        (" \\(outbuild document create --body-file <path>\\)", "")
    ].map { (try! NSRegularExpression(pattern: $0.0, options: .caseInsensitive), $0.1) }

    static func adapt(_ message: String) -> String {
        guard message.contains("outbuild") || message.contains("--") else { return message }
        return phrases.reduce(message) { text, phrase in
            let (expression, wording) = phrase
            guard let match = expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let range = Range(match.range, in: text) else { return text }
            var control = expression.replacementString(for: match, in: text, offset: 0, template: wording)
            if text[range].first?.isUppercase == true { control = control.prefix(1).uppercased() + control.dropFirst() }
            return text.replacingCharacters(in: range, with: control)
        }
    }
}
