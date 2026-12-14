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
            command("outbuild task renew", "Renew a lease"),
            command("outbuild document supersede", "Replace a document with a newer one"),
            command("outbuild agent join", "Join as a new agent"),
            CommandPaletteItem(id: "init", category: "Workspace", title: "Initialize New Project…",
                               subtitle: "Run outbuild init in a folder", icon: "folder.badge.plus",
                               shortcut: "⌘⇧N", destination: .initProject)
        ]
        let hits = SearchMatches.ranked(items, query: "new")
        XCTAssertEqual(hits.map(\.id), ["init", "outbuild agent join", "outbuild document supersede", "outbuild task renew"])
        XCTAssertEqual(SearchMatches.headings(for: hits, showTopHit: true), [1: "CLI Commands"])
        XCTAssertEqual(SearchMatches.ranked(items, query: "AGENT JOIN").first?.id, "outbuild agent join")
        XCTAssertEqual(SearchMatches.ranked(items, query: "outbuild task renew").first?.id, "outbuild task renew")
        XCTAssertEqual(SearchMatches.ranked(items, query: ""), items)
    }

    private func command(_ path: String, _ summary: String) -> CommandPaletteItem {
        let command = CatalogCommand(path: path, use: "", summary: summary, flags: [], runnable: true,
                                     requires_project: true, requires_terminal: false, local_actor_flag: false,
                                     required_flags: nil)
        return CommandPaletteItem(id: path, category: "CLI", title: path, subtitle: summary, icon: "terminal",
                                  shortcut: nil, destination: .cliCommand(command))
    }
}
