import SwiftUI

/// Display order is independent of recency, registration and the active profile.
struct ProjectOrder {
    var defaults: UserDefaults = .standard
    private let key = "dev.outbuild.desktop.projectOrder"

    func ordered(_ paths: [String]) -> [String] {
        var remaining = Set(paths)
        let saved = defaults.stringArray(forKey: key) ?? []
        return (saved + paths).filter { remaining.remove($0) != nil }
    }

    func move(_ source: String, onto target: String, in paths: [String]) -> [String] {
        guard source != target, let from = paths.firstIndex(of: source),
              let to = paths.firstIndex(of: target) else { return paths }
        var result = paths
        result.remove(at: from)
        result.insert(source, at: to)
        defaults.set(result, forKey: key)
        return result
    }

    func relocate(_ old: String, to new: String) {
        guard old != new, let saved = defaults.stringArray(forKey: key), saved.contains(old) else { return }
        defaults.set(saved.filter { $0 != new }.map { $0 == old ? new : $0 }, forKey: key)
    }
}

private struct ProjectFrames: PreferenceKey {
    static var defaultValue: [String: CGRect] { [:] }

    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

struct ProjectReorder: ViewModifier {
    let item: DiscoveredProject

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .background {
                GeometryReader { proxy in
                    Color.clear.preference(key: ProjectFrames.self, value: [item.id: proxy.frame(in: .global)])
                }
            }
            .accessibilityHint("Drag onto another project to reorder, or use the project menu.")
    }
}

/// Keep the gesture inside this list. Only a completed drop changes the saved order.
struct ProjectListDrag: ViewModifier {
    let workspace: Workspace
    @State private var frames: [String: CGRect] = [:]
    @GestureState private var drag: DragGesture.Value?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func row(at point: CGPoint) -> String? {
        frames.first { $0.value.contains(point) }?.key
    }

    func body(content: Content) -> some View {
        content
            .onPreferenceChange(ProjectFrames.self) { frames = $0 }
            .overlay {
                GeometryReader { proxy in
                    if let drag, let source = row(at: drag.startLocation),
                       let target = row(at: drag.location), source != target,
                       let origin = frames[source], let destination = frames[target] {
                        let edge = origin.minY < destination.minY ? destination.maxY : destination.minY
                        Rectangle().fill(OutBuildTheme.signal)
                            .frame(width: destination.width, height: 2)
                            .position(x: destination.midX - proxy.frame(in: .global).minX,
                                      y: edge - proxy.frame(in: .global).minY)
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 5, coordinateSpace: .global)
                    .updating($drag) { value, state, _ in state = value }
                    .onEnded { value in
                        guard let source = row(at: value.startLocation),
                              let target = row(at: value.location) else { return }
                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.23)) {
                            _ = workspace.moveProject(source, onto: target)
                        }
                    }
            )
    }
}

struct ProjectMoveCommands: View {
    @ObservedObject var workspace: Workspace
    let item: DiscoveredProject
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let projects = workspace.knownProjects.filter(\.existsOnDisk)
        if projects.count > 1, let index = projects.firstIndex(where: { $0.id == item.id }) {
            Divider()
            ForEach([-1, 1], id: \.self) { delta in
                let target = index + delta
                Button(delta < 0 ? "Move Earlier" : "Move Later") {
                    guard projects.indices.contains(target) else { return }
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.23)) {
                        _ = workspace.moveProject(item.id, onto: projects[target].id)
                    }
                }
                .disabled(!projects.indices.contains(target))
            }
            Divider()
        }
    }
}
