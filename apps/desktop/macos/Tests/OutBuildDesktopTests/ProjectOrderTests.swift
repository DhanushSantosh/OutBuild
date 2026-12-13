import Foundation
import XCTest
@testable import OutBuildDesktop

final class ProjectOrderTests: XCTestCase {
    func testCustomOrderSurvivesRediscoveryAndRelocation() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let order = ProjectOrder(defaults: defaults)
        let paths = ["a", "b", "c"]
        XCTAssertEqual(order.ordered(paths), paths)
        XCTAssertEqual(order.move("c", onto: "a", in: paths), ["c", "a", "b"])
        let restored = ProjectOrder(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        XCTAssertEqual(restored.ordered(["b", "a", "c"]), ["c", "a", "b"])
        XCTAssertEqual(restored.ordered(["d", "b", "c"]), ["c", "b", "d"])
        restored.relocate("c", to: "z")
        XCTAssertEqual(restored.ordered(["a", "b", "z"]), ["z", "a", "b"])
    }

    func testDownwardAndStaleDrops() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let order = ProjectOrder(defaults: defaults)
        let paths = ["a", "b", "c"]
        XCTAssertEqual(order.move("a", onto: "c", in: paths), ["b", "c", "a"])
        XCTAssertEqual(order.move("a", onto: "a", in: paths), paths)
        XCTAssertEqual(order.move("missing", onto: "b", in: paths), paths)
        XCTAssertEqual(order.ordered(paths), ["b", "c", "a"])
    }
}
