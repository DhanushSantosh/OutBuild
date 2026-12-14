import SwiftUI

/// Scope animation to navigation changes. Refreshes, typing and new events
/// keep the same panel identity and do not replay the transition.
enum PanelMotion {
    static func animation(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .timingCurve(0.22, 0.75, 0.25, 1, duration: 0.22)
    }

    static func transition(reduceMotion: Bool, offset: CGFloat = 12) -> AnyTransition {
        guard !reduceMotion else { return .identity }
        return .asymmetric(
            insertion: .opacity.combined(with: .offset(x: offset)),
            removal: .opacity.combined(with: .offset(x: -offset * 0.5))
        )
    }
}

struct PanelSwap<Key: Hashable, Content: View>: View {
    let selection: Key
    @ViewBuilder let content: Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            content
                .id(selection)
                .transition(PanelMotion.transition(reduceMotion: reduceMotion))
        }
        .animation(PanelMotion.animation(reduceMotion: reduceMotion), value: selection)
    }
}

/// Most local opens finish within the handoff. Avoid flashing a spinner
/// between two panels, while keeping feedback for slower workspaces.
struct WorkspaceLoading: View {
    @State private var visible = false

    var body: some View {
        ZStack {
            if visible {
                ProgressView("Loading workspace…")
                    .foregroundStyle(.secondary)
            }
        }
        .task {
            do {
                try await Task.sleep(for: .milliseconds(200))
                visible = true
            } catch { /* The workspace is already ready or navigation changed. */ }
        }
    }
}
