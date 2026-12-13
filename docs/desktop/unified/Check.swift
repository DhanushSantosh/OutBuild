@main struct Check {
  static func main() {
    var h = History()
    h.visit(.document)
    h.visit(.task)
    h.visit(.agent)
    for page in [Page.task, .document, .discussion] {
      h.back()
      precondition(h.here == Place(id: 0, page: page))
    }
    h.visit(.document, 1)
    h.resume(1)
    precondition(h.here.id == 2)
    h.visit(.task, 3)
    h.back()
    precondition(h.here.id == 2 && !h.canGoBack && h.canGoForward)
    h.resume(0)
    precondition(h.here == Place(id: 1, page: .document))
    h.back()
    precondition(h.here == Place(id: 0, page: .discussion))
    h.visit(.agent, 0)
    precondition(!h.canGoForward)
    h.resume(1)
    h.forward()
    precondition(h.here == Place(id: 3, page: .task))
    h.visit(.document, 0)
    precondition(h.here.id == 3)
  }
}
