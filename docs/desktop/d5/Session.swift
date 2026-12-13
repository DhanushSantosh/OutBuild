struct Request: Identifiable {
    let id: Int
    let title, author, question, context, update, report, finding, next: String

    static let samples = [
        Request(id: 0, title: "Team join recovery", author: "Claude",
            question: "Can you check the recovery steps before we close this review?",
            context: "Enrollment succeeded, but the local profile didn’t save. Would the agent need another grant?",
            update: "No new grant needed. I tested the retry with the original key and wrote up the recovery steps.",
            report: "Recovering Team access",
            finding: "The server retained the enrollment. After restoring write access to the profile folder, the agent reopened the project with the original key.",
            next: "Check the instructions for a Mac where the folder stays read-only. Can the agent tell which folder to repair?"),
        Request(id: 1, title: "Handoff guide", author: "Codex",
            question: "Is it clear who takes the next step after a handoff?",
            context: "The old guide says to release the task before another agent picks it up.",
            update: "I updated the guide to explain when to hand off and when to release.",
            report: "Returning work to its owner",
            finding: "The revised guide names the recipient and keeps the task history intact. It now distinguishes a direct handoff from returning work to the queue.",
            next: "Read the example from the recipient’s perspective. Check what happens if the offer expires."),
        Request(id: 2, title: "Project permissions", author: "Antigravity",
            question: "Would you know which files this grant covers?",
            context: "The confirmation showed a role without the affected paths.",
            update: "I added the file paths to the confirmation. Here’s the revised wording.",
            report: "Grant confirmation",
            finding: "The confirmation lists the project, recipient and allowed paths. A long folder name wraps onto a second line.",
            next: "Compare the two similarly named project folders. Make sure the difference is easy to spot."),
        Request(id: 3, title: "Offline drafts", author: "Claude",
            question: "Does the recovery flow explain how to keep both edits?",
            context: "Two people edited the same document while one Mac was offline.",
            update: "I tried reconnecting with two conflicting versions. Both were still available.",
            report: "Reconnecting a draft",
            finding: "The local draft remains available after reconnecting. The editor displays both versions before any new revision is saved.",
            next: "Check that dismissing the comparison leaves the draft untouched.")
    ]
}

struct Session {
    var current = 0
    var drafts: [Int: String] = [:]
    var replies: [Int: [String]] = [:]
    var offline = false
    var waiting: Bool { replies[current] != nil }

    mutating func submit(for id: Int) -> Bool {
        guard id == current, !offline, let text = drafts[id],
              text.contains(where: { !$0.isWhitespace }) else { return false }
        replies[id, default: []].append(text)
        drafts[id] = nil
        return true
    }
}
