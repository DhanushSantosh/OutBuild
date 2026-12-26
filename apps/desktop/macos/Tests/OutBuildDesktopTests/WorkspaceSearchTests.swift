import SwiftUI
import XCTest
@testable import OutBuildDesktop

final class WorkspaceSearchTests: XCTestCase {
    func testSearchRisesOnceAndFitsAtMinimumAndLargerWindowSizes() {
        for size in [CGSize(width: 920, height: 600), CGSize(width: 1115, height: 702),
                     CGSize(width: 1280, height: 800), CGSize(width: 1600, height: 1100)] {
            func layout(_ count: Int?, reduced: Bool = false) -> SearchSurfaceLayout {
                SearchSurfaceLayout(size: size, resultCount: count, reduceMotion: reduced, sectionCount: 2)
            }

            let idle = layout(nil)
            let raised = layout(1)
            XCTAssertGreaterThan(idle.editor.minY, raised.editor.minY)
            XCTAssertEqual(idle.resultsHeight, 0)
            XCTAssertEqual(raised.editor.midX, size.width / 2)
            for count in [0, 1, 2, 5, 8, 32, 200] {
                let result = layout(count)
                XCTAssertEqual(result.editor, raised.editor)
                XCTAssertGreaterThan(result.resultsHeight, 0)
                XCTAssertLessThanOrEqual(result.editor.maxY + SearchSurfaceLayout.gap + result.resultsHeight,
                                         size.height - 22)
                XCTAssertEqual(layout(nil, reduced: true).editor, layout(count, reduced: true).editor)
            }
        }
    }

    func testTopMatchPrecedesDescriptionAndSubstringMatches() {
        let items = [
            item("renew", "Renewal policy", "Task lease"),
            item("replace", "Replace the plan", "Superseded by a new version"),
            item("doc", "New Governed Document", "Author a spec"),
            item("task", "Add a New Task", "Create a work item")
        ]
        let hits = SearchMatches.ranked(items, query: "new")
        XCTAssertEqual(hits.map(\.id), ["doc", "task", "replace", "renew"])
        XCTAssertEqual(SearchMatches.headings(for: hits, showTopHit: true), [1: "More Results"])
        XCTAssertEqual(SearchMatches.headings(for: hits, showTopHit: false), [:])
        XCTAssertEqual(SearchMatches.headings(for: [hits[0]], showTopHit: true), [:])
        XCTAssertEqual(SearchMatches.ranked(items, query: "ADD A NEW TASK").first?.id, "task")
        XCTAssertEqual(SearchMatches.ranked(items, query: ""), items)
    }

    private func item(_ id: String, _ title: String, _ subtitle: String) -> CommandPaletteItem {
        CommandPaletteItem(id: id, category: "Workspace", title: title, subtitle: subtitle, icon: "doc",
                           shortcut: nil, destination: .refresh)
    }
}
