// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 dev-zy23
// See LICENSE for terms and NOTICE for the project license statement.

import Foundation

public struct PageSwipeDecision: Equatable, Sendable {
    public let handled: Bool
    /// -1 is the previous asset; +1 is the next asset.
    public let offset: Int?

    public init(handled: Bool, offset: Int? = nil) {
        self.handled = handled
        self.offset = offset
    }
    public static let ignored = PageSwipeDecision(handled: false)
}

public struct PageSwipeSample: Sendable {
    public enum Phase: Sendable { case none, mayBegin, began, changed, stationary, ended, cancelled }
    public let deltaX: Double
    public let deltaY: Double
    public let timestamp: TimeInterval
    public let phase: Phase
    public let isPrecise: Bool
    public let isMomentum: Bool
    public let isDirectionInverted: Bool

    public init(deltaX: Double, deltaY: Double = 0, timestamp: TimeInterval,
                phase: Phase, isPrecise: Bool = true, isMomentum: Bool = false,
                isDirectionInverted: Bool = false) {
        self.deltaX = deltaX; self.deltaY = deltaY; self.timestamp = timestamp
        self.phase = phase; self.isPrecise = isPrecise; self.isMomentum = isMomentum
        self.isDirectionInverted = isDirectionInverted
    }
}

/// Recognizes horizontal navigation without treating inertia as another gesture.
/// Keep this value alive across asset changes, including loading placeholders.
public struct PageSwipeTracker: Sendable {
    private enum Axis: Sendable { case undecided, horizontal, vertical }
    private let threshold: Double
    private let axisLockDistance: Double
    private let dominance: Double
    private let idleInterval: TimeInterval
    private let deduplicationInterval: TimeInterval
    private var axis = Axis.undecided
    private var active = false
    private var committed = false
    private var blocked = false
    private var x = 0.0
    private var y = 0.0
    private var travelledX = 0.0
    private var travelledY = 0.0
    private var lastUnphasedTimestamp: TimeInterval?
    private var lastNavigationTimestamp: TimeInterval?
    private var lastCancellationTimestamp: TimeInterval?
    private var lastInputTimestamp: TimeInterval?
    private var horizontalTail = false

    public init(threshold: Double = 72, axisLockDistance: Double = 10,
                dominance: Double = 1.4, idleInterval: TimeInterval = 0.32,
                deduplicationInterval: TimeInterval = 0.25) {
        self.threshold = max(1, threshold)
        self.axisLockDistance = max(1, axisLockDistance)
        self.dominance = max(1.1, dominance)
        self.idleInterval = max(0.05, idleInterval)
        self.deduplicationInterval = max(0.01, deduplicationInterval)
    }

    public mutating func cancelCurrentGesture(at timestamp: TimeInterval? = nil) {
        if let value = timestamp ?? lastInputTimestamp, value.isFinite { lastCancellationTimestamp = value }
        active = false; blocked = true; committed = false
        axis = .undecided; x = 0; y = 0; travelledX = 0; travelledY = 0
        horizontalTail = false
    }

    public mutating func handleScroll(_ sample: PageSwipeSample, enabled: Bool = true) -> PageSwipeDecision {
        guard sample.deltaX.isFinite, sample.deltaY.isFinite, sample.timestamp.isFinite else {
            cancelCurrentGesture(); return .ignored
        }
        lastInputTimestamp = sample.timestamp
        if sample.isMomentum { return PageSwipeDecision(handled: enabled && horizontalTail) }
        guard sample.isPrecise else { cancelCurrentGesture(); return .ignored }

        if sample.phase == .none {
            return handleUnphased(sample, enabled: enabled)
        }
        lastUnphasedTimestamp = nil
        if sample.phase == .mayBegin || sample.phase == .began {
            beginGesture(enabled: enabled)
        }
        guard enabled else { cancelCurrentGesture(); return .ignored }
        guard active && !blocked else { return .ignored }
        if sample.phase == .cancelled {
            let consumed = axis == .horizontal
            lastCancellationTimestamp = sample.timestamp
            active = false; horizontalTail = consumed
            return PageSwipeDecision(handled: consumed)
        }
        append(sample)
        let consumed = shouldConsume(sample)
        if sample.phase == .ended {
            active = false; horizontalTail = axis == .horizontal
            guard qualifiesForNavigation else { return PageSwipeDecision(handled: consumed) }
            return commit(at: sample.timestamp)
        }
        return PageSwipeDecision(handled: consumed)
    }

    /// Legacy swipe deltaX is +1 for a physical left swipe, -1 for a right swipe.
    /// Unlike scroll events, it is not affected by the natural scrolling setting.
    public mutating func handleSwipe(deltaX: Double, deltaY: Double, timestamp: TimeInterval,
                                     enabled: Bool = true) -> PageSwipeDecision {
        guard deltaX.isFinite, deltaY.isFinite, timestamp.isFinite else { return .ignored }
        lastInputTimestamp = timestamp
        guard enabled else { cancelCurrentGesture(at: timestamp); return .ignored }
        guard
              abs(deltaX) > 0.001, abs(deltaX) > abs(deltaY) * dominance else { return .ignored }
        // A precise unphased mouse gesture can last longer than the short legacy
        // deduplication window. Its later swipe event still belongs to that group.
        if active && committed, let previous = lastUnphasedTimestamp,
           timestamp >= previous, timestamp - previous < idleInterval {
            return PageSwipeDecision(handled: true)
        }
        if recentlyNavigatedOrCancelled(at: timestamp) { return PageSwipeDecision(handled: true) }
        lastNavigationTimestamp = timestamp
        active = false; committed = true; horizontalTail = true
        lastUnphasedTimestamp = timestamp
        return PageSwipeDecision(handled: true, offset: deltaX > 0 ? 1 : -1)
    }

    private mutating func handleUnphased(_ sample: PageSwipeSample, enabled: Bool) -> PageSwipeDecision {
        let newGroup = lastUnphasedTimestamp.map {
            sample.timestamp < $0 || sample.timestamp - $0 >= idleInterval
        } ?? true
        lastUnphasedTimestamp = sample.timestamp
        if newGroup {
            beginGesture(enabled: enabled && !recentlyNavigatedOrCancelled(at: sample.timestamp))
        }
        guard enabled else { cancelCurrentGesture(); return .ignored }
        guard active && !blocked else { return .ignored }
        append(sample)
        let consumed = shouldConsume(sample)
        horizontalTail = axis == .horizontal
        guard !committed, qualifiesForNavigation else { return PageSwipeDecision(handled: consumed) }
        return commit(at: sample.timestamp)
    }

    private mutating func beginGesture(enabled: Bool) {
        active = true; committed = false; blocked = !enabled
        axis = .undecided; x = 0; y = 0; travelledX = 0; travelledY = 0
        horizontalTail = false
    }

    private mutating func append(_ sample: PageSwipeSample) {
        // AppKit has already applied the user's natural-scroll preference. Undo it
        // so navigation consistently follows the physical finger direction.
        let multiplier = sample.isDirectionInverted ? -1.0 : 1.0
        x += sample.deltaX * multiplier; y += sample.deltaY * multiplier
        travelledX += abs(sample.deltaX); travelledY += abs(sample.deltaY)
        guard axis == .undecided else { return }
        if travelledY >= axisLockDistance && travelledY > travelledX * dominance { axis = .vertical }
        else if travelledX >= axisLockDistance && travelledX > travelledY * dominance { axis = .horizontal }
    }

    private var qualifiesForNavigation: Bool {
        !committed && axis == .horizontal && abs(x) >= threshold && abs(x) > abs(y) * dominance
    }

    private func shouldConsume(_ sample: PageSwipeSample) -> Bool {
        if axis == .horizontal { return true }
        if axis == .vertical { return false }
        return abs(sample.deltaX) > abs(sample.deltaY) * dominance && sample.deltaX != 0
    }

    private mutating func commit(at timestamp: TimeInterval) -> PageSwipeDecision {
        committed = true; horizontalTail = true; lastNavigationTimestamp = timestamp
        return PageSwipeDecision(handled: true, offset: x > 0 ? 1 : -1)
    }

    private func recentlyNavigatedOrCancelled(at timestamp: TimeInterval) -> Bool {
        [lastNavigationTimestamp, lastCancellationTimestamp].compactMap { $0 }.contains {
            timestamp >= $0 && timestamp - $0 < deduplicationInterval
        }
    }
}
