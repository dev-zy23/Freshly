// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 dev-zy23
// See LICENSE for terms and NOTICE for the project license statement.

import XCTest
@testable import VisualLibraryCore

final class PageSwipeTests: XCTestCase {
    private func sample(_ x: Double, _ y: Double = 0, at time: Double,
                        phase: PageSwipeSample.Phase, precise: Bool = true,
                        momentum: Bool = false, inverted: Bool = false) -> PageSwipeSample {
        PageSwipeSample(deltaX: x, deltaY: y, timestamp: time, phase: phase,
                        isPrecise: precise, isMomentum: momentum, isDirectionInverted: inverted)
    }

    func testPhysicalDirectionIsStableForBothNaturalScrollingSettings() {
        for inverted in [false, true] {
            for physicalDirection in [-1.0, 1.0] {
                var tracker = PageSwipeTracker()
                let delta = physicalDirection * (inverted ? -1 : 1) * 45
                XCTAssertNil(tracker.handleScroll(sample(delta, at: 1, phase: .began, inverted: inverted)).offset)
                XCTAssertNil(tracker.handleScroll(sample(delta, at: 1.1, phase: .changed, inverted: inverted)).offset)
                XCTAssertEqual(tracker.handleScroll(sample(0, at: 1.2, phase: .ended, inverted: inverted)).offset, Int(physicalDirection))
            }
        }
    }

    func testTrackpadCommitsOnlyAtEndAndDoesNotRepeatForMomentumOrLegacySwipe() {
        var tracker = PageSwipeTracker()
        XCTAssertNil(tracker.handleScroll(sample(100, at: 1, phase: .began)).offset)
        XCTAssertNil(tracker.handleScroll(sample(80, at: 1.1, phase: .changed)).offset)
        XCTAssertEqual(tracker.handleScroll(sample(0, at: 1.2, phase: .ended)).offset, 1)
        let momentum = tracker.handleScroll(sample(600, at: 1.25, phase: .none, momentum: true))
        XCTAssertTrue(momentum.handled)
        XCTAssertNil(momentum.offset)
        XCTAssertNil(tracker.handleScroll(sample(0, at: 1.3, phase: .ended)).offset)
        XCTAssertNil(tracker.handleSwipe(deltaX: 1, deltaY: 0, timestamp: 1.3).offset)
        // A genuinely new phased gesture does not wait for an arbitrary cooldown.
        XCTAssertNil(tracker.handleScroll(sample(-90, at: 1.35, phase: .began)).offset)
        XCTAssertEqual(tracker.handleScroll(sample(0, at: 1.4, phase: .ended)).offset, -1)
    }

    func testVerticalGestureStaysVerticalDespiteHorizontalTail() {
        var tracker = PageSwipeTracker()
        XCTAssertFalse(tracker.handleScroll(sample(2, 40, at: 1, phase: .began)).handled)
        XCTAssertFalse(tracker.handleScroll(sample(140, 1, at: 1.1, phase: .changed)).handled)
        XCTAssertNil(tracker.handleScroll(sample(0, at: 1.2, phase: .ended)).offset)
        XCTAssertFalse(tracker.handleScroll(sample(30, 300, at: 1.3, phase: .none, momentum: true)).handled)
    }

    func testShortDiagonalAndReversedGesturesDoNotNavigate() {
        for movement in [[(8.0, 0.0)], [(85.0, 75.0)], [(90.0, 0.0), (-80.0, 0.0)]] {
            var tracker = PageSwipeTracker()
            for (index, value) in movement.enumerated() {
                let decision = tracker.handleScroll(sample(value.0, value.1, at: 1 + Double(index) / 10,
                                                           phase: index == 0 ? .began : .changed))
                XCTAssertNil(decision.offset)
                if value.1 > 0 { XCTAssertFalse(decision.handled, "Ambiguous diagonal motion must remain available for vertical scrolling") }
            }
            XCTAssertNil(tracker.handleScroll(sample(0, at: 2, phase: .ended)).offset)
        }
    }

    func testCancelledGestureNeverCommitsEvenAfterThreshold() {
        var tracker = PageSwipeTracker()
        XCTAssertNil(tracker.handleScroll(sample(130, at: 1, phase: .began)).offset)
        let cancellation = tracker.handleScroll(sample(0, at: 1.1, phase: .cancelled))
        XCTAssertTrue(cancellation.handled)
        XCTAssertNil(cancellation.offset)
        XCTAssertNil(tracker.handleSwipe(deltaX: 1, deltaY: 0, timestamp: 1.2).offset)
        XCTAssertNil(tracker.handleScroll(sample(0, at: 1.3, phase: .ended)).offset)
    }

    func testPreciseUnphasedMouseGestureUsesIdleGroupingAndOnlyCommitsOnce() {
        var tracker = PageSwipeTracker()
        let offsets = (0..<12).compactMap { index in
            tracker.handleScroll(sample(20, at: 1 + Double(index) * 0.02, phase: .none)).offset
        }
        XCTAssertEqual(offsets, [1])
        XCTAssertNil(tracker.handleScroll(sample(400, at: 1.3, phase: .none, momentum: true)).offset)
        XCTAssertEqual(tracker.handleScroll(sample(-100, at: 1.8, phase: .none)).offset, -1)
    }

    func testZoomOrDraggingDisablesTheWholeCurrentGesture() {
        var tracker = PageSwipeTracker()
        _ = tracker.handleScroll(sample(90, at: 1, phase: .began))
        XCTAssertNil(tracker.handleScroll(sample(30, at: 1.1, phase: .changed), enabled: false).offset)
        XCTAssertNil(tracker.handleScroll(sample(100, at: 1.2, phase: .changed)).offset)
        XCTAssertNil(tracker.handleScroll(sample(0, at: 1.3, phase: .ended)).offset)
        _ = tracker.handleScroll(sample(90, at: 2, phase: .began))
        XCTAssertEqual(tracker.handleScroll(sample(0, at: 2.1, phase: .ended)).offset, 1)

        tracker.cancelCurrentGesture()
        XCTAssertNil(tracker.handleScroll(sample(100, at: 2.15, phase: .none)).offset)
        XCTAssertEqual(tracker.handleScroll(sample(100, at: 2.6, phase: .none)).offset, 1)
    }

    func testWheelVerticalSwipeAndInvalidSamplesAreIgnored() {
        var tracker = PageSwipeTracker()
        XCTAssertEqual(tracker.handleScroll(sample(300, at: 1, phase: .none, precise: false)), .ignored)
        XCTAssertEqual(tracker.handleScroll(sample(0, 300, at: 2, phase: .none)), .ignored)
        XCTAssertNil(tracker.handleSwipe(deltaX: 0, deltaY: 1, timestamp: 3).offset)
        XCTAssertEqual(tracker.handleScroll(sample(.nan, at: 4, phase: .began)), .ignored)
        XCTAssertEqual(tracker.handleScroll(sample(100, at: .infinity, phase: .changed)), .ignored)
        XCTAssertNil(tracker.handleScroll(sample(100, at: 5, phase: .changed)).offset)
    }

    func testLegacySwipeUsesDeviceDirectionAndDeduplicatesItsOwnTail() {
        var tracker = PageSwipeTracker()
        XCTAssertEqual(tracker.handleSwipe(deltaX: 1, deltaY: 0, timestamp: 1).offset, 1)
        XCTAssertNil(tracker.handleSwipe(deltaX: 1, deltaY: 0, timestamp: 1.1).offset)
        XCTAssertNil(tracker.handleScroll(sample(150, at: 1.15, phase: .none)).offset)
        XCTAssertEqual(tracker.handleSwipe(deltaX: -1, deltaY: 0, timestamp: 2).offset, -1)
    }

    func testLongUnphasedGestureDoesNotNavigateAgainThroughItsLegacyTail() {
        var tracker = PageSwipeTracker()
        XCTAssertEqual(tracker.handleScroll(sample(100, at: 1, phase: .none)).offset, 1)
        XCTAssertNil(tracker.handleScroll(sample(20, at: 1.2, phase: .none)).offset)
        XCTAssertNil(tracker.handleScroll(sample(20, at: 1.4, phase: .none)).offset)
        XCTAssertNil(tracker.handleSwipe(deltaX: 1, deltaY: 0, timestamp: 1.5).offset)
        XCTAssertEqual(tracker.handleSwipe(deltaX: -1, deltaY: 0, timestamp: 2).offset, -1)
    }

    func testExplicitOrInferredCancellationTimestampSuppressesLegacySwipe() {
        for explicitTimestamp in [false, true] {
            var tracker = PageSwipeTracker()
            _ = tracker.handleScroll(sample(100, at: 1, phase: .began))
            tracker.cancelCurrentGesture(at: explicitTimestamp ? 1.1 : nil)
            XCTAssertNil(tracker.handleSwipe(deltaX: 1, deltaY: 0, timestamp: 1.15).offset)
            XCTAssertEqual(tracker.handleSwipe(deltaX: -1, deltaY: 0, timestamp: 1.7).offset, -1)
        }
    }
}
