// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 dev-zy23
// See LICENSE for terms and NOTICE for the project license statement.

import Foundation

/// Selection follows the visible ordering; Shift keeps its original range anchor.
public struct AssetSelection: Equatable, Sendable {
    public private(set) var ids: Set<String> = []
    public private(set) var focusedID: String?
    public private(set) var anchorID: String?

    public init() {}

    public mutating func replace(_ ids: Set<String>, focusedID: String?, orderedIDs: [String]) {
        self.ids = ids.intersection(orderedIDs)
        self.focusedID = focusedID.flatMap { self.ids.contains($0) ? $0 : nil }
            ?? orderedIDs.first { self.ids.contains($0) }
        anchorID = self.focusedID
    }

    public mutating func select(_ id: String, orderedIDs: [String], toggle: Bool = false, range: Bool = false) {
        guard let index = orderedIDs.firstIndex(of: id) else { return }
        ids.formIntersection(orderedIDs)
        if range, let anchor = anchorID ?? focusedID, let start = orderedIDs.firstIndex(of: anchor) {
            let values = Set(orderedIDs[min(start, index)...max(start, index)])
            ids = toggle ? ids.union(values) : values
            focusedID = id
        } else if toggle {
            if ids.contains(id) { ids.remove(id) } else { ids.insert(id) }
            focusedID = ids.contains(id) ? id : orderedIDs.first { ids.contains($0) }
            anchorID = id
        } else {
            ids = [id]; focusedID = id; anchorID = id
        }
    }
}
