import SwiftUI

/// What the person can do with a card.
struct AgentCardActions {
    var allow: (String?) -> Void = { _ in }
    var allowForChat: () -> Void = {}
    var decline: (String?) -> Void = { _ in }
    var answer: (String) -> Void = { _ in }
    var skip: () -> Void = {}
}

/// A change, a plan or a question that waits in a reply. Everything above the
/// buttons is made from the change itself, except what is marked as the agent's
/// own words.
struct AgentCardView: View {
    let card: AgentCard
    let actions: AgentCardActions
    /// A card can arrive under the pointer, so a click that was meant for
    /// something else must not allow it.
    @State private var isReady = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let question = card.question { self.question(question) } else { changes }
        }
        .background(OutBuildTheme.subtleFill, in: shape)
        .overlay(shape.strokeBorder(OutBuildTheme.hairline, lineWidth: 1))
        .task {
            try? await Task.sleep(for: .milliseconds(600))
            isReady = true
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(card.question == nil ? "Proposed change" : "Question")
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 16, style: .continuous) }

    // MARK: Changes

    private var isPlan: Bool { card.steps.count > 1 }

    @ViewBuilder
    private var changes: some View {
        if isPlan {
            VStack(alignment: .leading, spacing: 4) {
                Text(card.title ?? "\(card.steps.count) changes").font(.system(size: 15, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Text(progress).font(.system(size: 12.5)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16).padding(.vertical, 13)
            Hairline()
        }
        ForEach(Array(card.steps.enumerated()), id: \.element.id) { index, step in
            if index > 0 { Hairline().padding(.leading, 16) }
            AgentStepView(step: step, number: isPlan ? index + 1 : nil, canChoose: isPlan && isReady && !card.isRunning && canRun(step),
                          needsJoin: isPlan && step.state == .waiting && !canRun(step), actions: actions)
        }
        if let reason = card.reason { words("Why, in the agent’s words", reason) }
        if let reply = card.reply { words("You wrote", reply) }
        if card.isWaiting { buttons }
    }

    private var progress: String {
        let done = card.steps.filter { $0.state == .done }.count
        if card.isWaiting || card.isRunning { return done == 0 ? "\(card.steps.count) changes, in this order" : "\(done) of \(card.steps.count) done" }
        return done == card.steps.count ? "All done" : "\(done) of \(card.steps.count) done"
    }

    private func canRun(_ step: AgentCard.Step) -> Bool {
        step.action.lane != .own
            || !card.steps.contains { $0.action == .join && $0.projectID == step.projectID && $0.state != .done }
    }

    private func words(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 12)).foregroundStyle(.tertiary)
            Text(text).font(.system(size: 13.5)).foregroundStyle(.secondary).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16).padding(.vertical, 11)
        .overlay(alignment: .top) { Hairline() }
    }

    private var buttons: some View {
        let asked = card.asked, single = asked.count == 1 ? asked[0] : nil
        let isPermanent = card.steps.contains { $0.state == .waiting && $0.action.isPermanent }
        return HStack(spacing: 10) {
            Button(allowTitle) { actions.allow(nil) }
                .outbuildGlassButton(prominent: true, tint: isPermanent ? OutBuildTheme.dangerTint : OutBuildTheme.actionTint)
            Button(isPlan ? "Decline All" : single?.action.lane == .protected ? "Not Now" : "Decline") { actions.decline(nil) }
                .outbuildGlassButton()
            Spacer(minLength: 0)
            if let single, single.action.lane == .own {
                Button("Allow \(single.action.plural) in this chat") { actions.allowForChat() }
                    .buttonStyle(.link).font(.system(size: 12.5))
                    .help("Stops asking about \(single.action.plural) in \(single.projectName) until this chat or OutBuild closes")
            }
        }
        .controlSize(.regular)
        .disabled(!isReady || card.isRunning)
        .padding(.horizontal, 16).padding(.vertical, 12)
        .overlay(alignment: .top) { Hairline() }
    }

    private var allowTitle: String {
        if card.steps.first?.action.lane == .protected { return "Open…" }
        return isPlan ? "Allow All" : "Allow"
    }

    // MARK: A question

    @ViewBuilder
    private func question(_ text: String) -> some View {
        Text(text).font(.system(size: 15, weight: .semibold)).textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 10)
        if card.isWaiting {
            VStack(spacing: 6) {
                ForEach(card.choices, id: \.self) { choice in
                    AgentChoice(title: choice) { actions.answer(choice) }
                }
            }
            .padding(.horizontal, 12)
            HStack {
                Text("Or write your own answer below.").foregroundStyle(.tertiary)
                Spacer()
                Button("Skip") { actions.skip() }.buttonStyle(.link)
            }
            .font(.system(size: 12.5)).padding(.horizontal, 16).padding(.vertical, 11)
            .disabled(!isReady)
        } else {
            Label(card.answer ?? "Not answered", systemImage: card.answer == nil ? "minus.circle" : "checkmark")
                .font(.system(size: 13.5)).foregroundStyle(.secondary).textSelection(.enabled)
                .padding(.horizontal, 16).padding(.bottom, 14)
        }
    }
}

private struct AgentChoice: View {
    let title: String
    let run: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: run) {
            Text(title).font(.system(size: 13.5)).multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12).padding(.vertical, 9)
                .background(hovered ? OutBuildTheme.selectionFill : OutBuildTheme.subtleFill,
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

/// One change: what it does, who signs it, and how it ended. Once it has ended
/// it folds to a line.
private struct AgentStepView: View {
    let step: AgentCard.Step
    let number: Int?
    let canChoose: Bool
    let needsJoin: Bool
    let actions: AgentCardActions
    @State private var opened: Bool?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isOpen: Bool { opened ?? !step.isSettled }
    private var hasDetails: Bool { !step.rows.isEmpty || !step.text.isEmpty || step.impact != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                mark.frame(width: 18)
                VStack(alignment: .leading, spacing: 3) {
                    Text(step.title).font(.system(size: 14.5, weight: .medium)).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(caption).font(.system(size: 12.5)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let result = step.result {
                        Text(result).font(.system(size: 12.5)).textSelection(.enabled)
                            .foregroundStyle([.failed, .changed].contains(step.state) ? OutBuildTheme.halted : .secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
                trailing
            }
            if isOpen, hasDetails { details.padding(.leading, 28).transition(.opacity) }
        }
        .padding(.horizontal, 16).padding(.vertical, 13)
    }

    private var caption: String {
        let signer = switch step.action.lane {
        case .own: "signed by OutBuild Agent (\(step.signer))"
        case .yours: "signed by you (\(step.signer))"
        case .protected: "you finish it in the app’s own window"
        }
        return "In \(step.projectName), \(signer)" + (needsJoin ? ". It has to join first." : "")
    }

    @ViewBuilder
    private var trailing: some View {
        if canChoose, step.state == .waiting {
            HStack(spacing: 6) {
                Button("Allow") { actions.allow(step.id) }
                Button("Decline") { actions.decline(step.id) }
            }
            .controlSize(.small).fixedSize()
        }
        if let link = step.link { Link("Open", destination: link).font(.system(size: 12.5)) }
        if hasDetails, number != nil || step.isSettled {
            Button { withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { opened = !isOpen } } label: {
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isOpen ? 90 : 0)).frame(width: 22, height: 22).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isOpen ? "Hide Details" : "Show Details")
        }
    }

    @ViewBuilder
    private var mark: some View {
        switch step.state {
        case .waiting:
            if let number { Text("\(number)").font(.system(size: 13).monospacedDigit()).foregroundStyle(.secondary) } else {
                Image(systemName: step.action.lane == .protected ? "lock" : "square.and.pencil").foregroundStyle(.secondary).accessibilityHidden(true)
            }
        case .running: ProgressView().controlSize(.mini).accessibilityLabel("Running")
        case .done: symbol("checkmark.circle.fill", OutBuildTheme.verified, "Done")
        case .opened: symbol("macwindow", .secondary, "Opened")
        case .declined: symbol("xmark.circle", .secondary, "Declined")
        case .skipped, .unanswered: symbol("minus.circle", .secondary, "Not done")
        case .failed, .changed: symbol("exclamationmark.triangle.fill", OutBuildTheme.halted, "Didn't work")
        }
    }

    private func symbol(_ name: String, _ color: some ShapeStyle, _ label: String) -> some View {
        Image(systemName: name).foregroundStyle(color).accessibilityLabel(label).help(label)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !step.rows.isEmpty {
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 5) {
                    ForEach(Array(step.rows.enumerated()), id: \.offset) { _, row in
                        GridRow {
                            Text(row.label).foregroundStyle(.secondary)
                            value(row).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .font(.system(size: 13))
            }
            if !step.text.isEmpty { AgentCardText(lines: step.text) }
            if let impact = step.impact {
                Text(impact).font(.system(size: 12.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func value(_ row: AgentCard.Row) -> Text {
        guard let was = row.was else { return Text(row.value) }
        return Text(was.isEmpty ? "None" : was).strikethrough().foregroundStyle(.secondary) + Text("  →  ").foregroundStyle(.tertiary) + Text(row.value)
    }
}

/// The exact text of a message or document, or the lines an edit changes. It is
/// plain text on purpose: formatting could hide part of what is being allowed.
private struct AgentCardText: View {
    let lines: [AgentCard.Line]
    @State private var showsAll = false
    private static let few = 10

    private var isLong: Bool { lines.count > Self.few || lines.contains { $0.text.count > 600 } }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array((showsAll ? lines[...] : lines.prefix(Self.few)).enumerated()), id: \.offset) { _, line in row(line) }
            }
            .font(.system(size: 13)).textSelection(.enabled)
            .padding(.vertical, 8)
            .background(OutBuildTheme.subtleFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            if isLong {
                Button(showsAll ? "Show Less" : lines.count > Self.few ? "Show All \(lines.count) Lines" : "Show All") { showsAll.toggle() }
                    .buttonStyle(.link).font(.system(size: 12.5))
            }
        }
    }

    @ViewBuilder
    private func row(_ line: AgentCard.Line) -> some View {
        if line.mark == .gap {
            Text("…").foregroundStyle(.tertiary).padding(.horizontal, 12).accessibilityLabel("Lines left out")
        } else {
            let isMarked = line.mark != .same
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if lines.contains(where: { $0.mark != .same }) {
                    Text(line.mark == .added ? "+" : line.mark == .removed ? "−" : " ").monospaced().foregroundStyle(tint(line))
                        .accessibilityLabel(line.mark == .added ? "Added" : line.mark == .removed ? "Removed" : "")
                }
                Text(line.text.isEmpty ? " " : line.text).lineLimit(showsAll ? nil : 8)
                    .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 12).padding(.vertical, 1.5)
            .background(isMarked ? tint(line).opacity(0.10) : .clear)
        }
    }

    private func tint(_ line: AgentCard.Line) -> Color {
        line.mark == .added ? OutBuildTheme.verified : line.mark == .removed ? OutBuildTheme.halted : .secondary
    }
}
