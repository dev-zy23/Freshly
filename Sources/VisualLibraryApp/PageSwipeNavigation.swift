// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 dev-zy23
// See LICENSE for terms and NOTICE for the project license statement.

import AppKit
import Combine
import VisualLibraryCore

/// Owned by the preview, rather than its temporarily recreated media view, so
/// one Magic Mouse gesture cannot turn several pages while the image reloads.
@MainActor final class LocalPageSwipeNavigation: ObservableObject {
    private var tracker = PageSwipeTracker()

    func handleScroll(_ event: NSEvent, enabled: Bool) -> PageSwipeDecision {
        guard event.type == .scrollWheel else { return .ignored }
        return tracker.handleScroll(PageSwipeSample(
            deltaX: Double(event.scrollingDeltaX), deltaY: Double(event.scrollingDeltaY),
            timestamp: event.timestamp, phase: phase(event.phase),
            isPrecise: event.hasPreciseScrollingDeltas, isMomentum: !event.momentumPhase.isEmpty,
            isDirectionInverted: event.isDirectionInvertedFromDevice
        ), enabled: enabled)
    }

    func handleSwipe(_ event: NSEvent, enabled: Bool) -> PageSwipeDecision {
        guard event.type == .swipe else { return .ignored }
        return tracker.handleSwipe(deltaX: Double(event.deltaX), deltaY: Double(event.deltaY),
                                   timestamp: event.timestamp, enabled: enabled)
    }

    func cancelCurrentGesture(at timestamp: TimeInterval? = nil) { tracker.cancelCurrentGesture(at: timestamp) }

    private func phase(_ value: NSEvent.Phase) -> PageSwipeSample.Phase {
        if value.contains(.cancelled) { return .cancelled }
        if value.contains(.ended) { return .ended }
        if value.contains(.began) { return .began }
        if value.contains(.mayBegin) { return .mayBegin }
        if value.contains(.changed) { return .changed }
        if value.contains(.stationary) { return .stationary }
        return .none
    }
}
