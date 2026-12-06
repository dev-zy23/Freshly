// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 dev-zy23
// See LICENSE for terms and NOTICE for the project license statement.

import XCTest
@testable import VisualLibraryCore

final class SelectionTests: XCTestCase {
    func testCommandToggleAndShiftRangeKeepTheAnchor() {
        var selection = AssetSelection()
        let order = ["a", "b", "c", "d", "e"]
        selection.select("b", orderedIDs: order)
        selection.select("e", orderedIDs: order, range: true)
        XCTAssertEqual(selection.ids, ["b", "c", "d", "e"])
        selection.select("c", orderedIDs: order, range: true)
        XCTAssertEqual(selection.ids, ["b", "c"])
        XCTAssertEqual(selection.anchorID, "b")
        selection.select("a", orderedIDs: order, toggle: true)
        XCTAssertEqual(selection.ids, ["a", "b", "c"])
        selection.select("b", orderedIDs: order, toggle: true)
        XCTAssertEqual(selection.ids, ["a", "c"])
        XCTAssertTrue(selection.ids.contains(selection.focusedID!))
    }

    func testReverseRangeAndVisibleReplacementCannotKeepHiddenIDs() {
        var selection = AssetSelection()
        selection.select("d", orderedIDs: ["a", "b", "c", "d"])
        selection.select("b", orderedIDs: ["a", "b", "c", "d"], range: true)
        XCTAssertEqual(selection.ids, ["b", "c", "d"])
        selection.replace(selection.ids, focusedID: "d", orderedIDs: ["a", "c"])
        XCTAssertEqual(selection.ids, ["c"])
        XCTAssertEqual(selection.focusedID, "c")
        selection.select("outside", orderedIDs: ["a", "c"])
        XCTAssertEqual(selection.ids, ["c"])
    }
}
