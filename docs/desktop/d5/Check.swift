@main
struct Check {
    static func main() {
        precondition(Set(Request.samples.map { $0.author }) == ["Claude", "Codex", "OpenCode"])
        var s = Session()
        s.drafts[0] = "Keep the original key."
        s.current = 1
        precondition(!s.submit(for: 0))
        s.drafts[1] = "  "
        precondition(!s.submit(for: 1))
        s.drafts[1] = "Explain expiry."
        s.offline = true
        precondition(!s.submit(for: 1))
        s.offline = false
        precondition(s.submit(for: 1) && s.waiting)
        precondition(!s.submit(for: 1))
        s.current = 0
        precondition(!s.waiting && s.drafts[0] == "Keep the original key.")
        precondition(s.submit(for: 0))
        s.drafts[0] = "Show the folder."
        precondition(s.submit(for: 0))
        precondition(s.replies[0] == ["Keep the original key.", "Show the folder."])
        precondition(s.replies[1] == ["Explain expiry."])
        print("Session checks passed")
    }
}
