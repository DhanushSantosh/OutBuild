enum Page: String, CaseIterable {
  case discussion = "Discussion"
  case document = "Evidence"
  case task = "Task"
  case agent = "Agent"
  var symbol: String {
    switch self {
    case .discussion: "bubble.left.and.bubble.right"
    case .document: "doc.text"
    case .task: "checklist"
    case .agent: "person"
    }
  }
}
struct Place: Hashable {
  var id: Int
  var page: Page
  var project: Int { id / 2 }
  var name: String { project == 0 ? "OutBuild" : "Little Systems" }
}
struct History {
  private struct Route {
    var here: Place
    var past = [Place]()
    var future = [Place]()
  }
  private var routes = [0, 2].map { Route(here: Place(id: $0, page: .discussion)) }
  private var active = 0
  var here: Place { routes[active].here }
  var canGoBack: Bool { !routes[active].past.isEmpty }
  var canGoForward: Bool { !routes[active].future.isEmpty }
  var projects: [Place] { routes.map(\.here) }

  mutating func visit(_ page: Page, _ id: Int? = nil) {
    let dest = Place(id: id ?? here.id, page: page)
    guard dest.project == active, dest != here else { return }
    let previous = here
    routes[active].past.append(previous)
    routes[active].future.removeAll()
    routes[active].here = dest
  }

  mutating func resume(_ project: Int) {
    if routes.indices.contains(project) { active = project }
  }

  mutating func back() {
    let previous = here
    guard let dest = routes[active].past.popLast() else { return }
    routes[active].future.append(previous)
    routes[active].here = dest
  }

  mutating func forward() {
    let previous = here
    guard let dest = routes[active].future.popLast() else { return }
    routes[active].past.append(previous)
    routes[active].here = dest
  }
}
