enum Page: String, CaseIterable {
  case discussion = "Discussion"
  case document = "Evidence"
  case task = "Task"
  case agent = "Agent"
  case inbox = "All Projects"
  var symbol: String {
    switch self {
    case .discussion: "bubble.left.and.bubble.right"
    case .document: "doc.text"
    case .task: "checklist"
    case .agent: "person"
    case .inbox: "tray"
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
  var here = Place(id: 0, page: .discussion)
  var past = [Place]()
  var future = [Place]()
  var last = [0: Place(id: 0, page: .discussion), 1: Place(id: 2, page: .discussion)]
  mutating func visit(_ page: Page, _ id: Int? = nil) {
    let dest = Place(id: id ?? here.id, page: page)
    guard dest != here else { return }
    past.append(here)
    future.removeAll()
    set(dest)
  }
  mutating func set(_ dest: Place) {
    here = dest
    if dest.page != .inbox { last[dest.project] = dest }
  }
  mutating func resume(_ project: Int) {
    if let p = last[project] { visit(p.page, p.id) }
  }
  mutating func back() {
    if let p = past.popLast() {
      future.append(here)
      set(p)
    }
  }
  mutating func forward() {
    if let p = future.popLast() {
      past.append(here)
      set(p)
    }
  }
}
