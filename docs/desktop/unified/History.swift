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

enum GlobalPage: String, CaseIterable, Hashable {
  case attention = "Needs You"
  case projects = "Projects"
  case identities = "Identities & CLI"
  var symbol: String {
    switch self {
    case .attention: "tray"
    case .projects: "square.grid.2x2"
    case .identities: "person.badge.key"
    }
  }
}

struct Place: Hashable {
  var id: Int
  var page: Page
  var project: Int { id / 2 }
  var name: String {
    switch project {
    case 0: "OutBuild"
    case 1: "Little Systems"
    default: "Project \(project + 1)"
    }
  }
}

struct History {
  private struct Route {
    var here: Place
    var past = [Place]()
    var future = [Place]()
    var active = true
  }
  private var routes = [0, 2].map { Route(here: Place(id: $0, page: .discussion)) }
  private var active = 0
  private(set) var isGlobal = false
  private(set) var globalPage: GlobalPage = .attention
  private var globalPast = [GlobalPage]()
  private var globalFuture = [GlobalPage]()

  var here: Place { routes[active].here }
  var canGoBack: Bool { isGlobal ? !globalPast.isEmpty : !routes[active].past.isEmpty }
  var canGoForward: Bool { isGlobal ? !globalFuture.isEmpty : !routes[active].future.isEmpty }
  var projects: [Place] { routes.filter(\.active).map(\.here) }

  mutating func visit(_ page: Page, _ id: Int? = nil) {
    let dest = Place(id: id ?? here.id, page: page)
    guard !isGlobal, dest.project == active, dest != here else { return }
    let previous = here
    routes[active].past.append(previous)
    routes[active].future.removeAll()
    routes[active].here = dest
  }

  mutating func enterGlobal(_ page: GlobalPage? = nil) {
    if !isGlobal {
      isGlobal = true
      if let page { globalPage = page }
    } else if let page {
      visitGlobal(page)
    }
  }

  mutating func visitGlobal(_ page: GlobalPage) {
    if !isGlobal {
      isGlobal = true
      if page != globalPage {
        globalPast.append(globalPage)
        globalFuture.removeAll()
        globalPage = page
      }
      return
    }
    guard page != globalPage else { return }
    globalPast.append(globalPage)
    globalFuture.removeAll()
    globalPage = page
  }

  mutating func resume(_ project: Int) {
    guard routes.indices.contains(project), routes[project].active else { return }
    isGlobal = false
    active = project
  }

  mutating func openFromGlobal(project: Int, id: Int, page: Page) {
    guard routes.indices.contains(project), routes[project].active else { return }
    isGlobal = false
    active = project
    visit(page, id)
  }

  @discardableResult
  mutating func addProject() -> Int {
    let idx = routes.count
    routes.append(Route(here: Place(id: idx * 2, page: .discussion)))
    return idx
  }

  mutating func removeProject(_ project: Int) {
    guard routes.indices.contains(project) else { return }
    routes[project].active = false
    if active == project {
      isGlobal = true
      globalPage = .projects
    }
  }

  mutating func back() {
    if isGlobal {
      guard let dest = globalPast.popLast() else { return }
      globalFuture.append(globalPage)
      globalPage = dest
      return
    }
    let previous = here
    guard let dest = routes[active].past.popLast() else { return }
    routes[active].future.append(previous)
    routes[active].here = dest
  }

  mutating func forward() {
    if isGlobal {
      guard let dest = globalFuture.popLast() else { return }
      globalPast.append(globalPage)
      globalPage = dest
      return
    }
    let previous = here
    guard let dest = routes[active].future.popLast() else { return }
    routes[active].past.append(previous)
    routes[active].here = dest
  }
}
