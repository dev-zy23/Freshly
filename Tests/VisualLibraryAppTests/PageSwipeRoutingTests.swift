// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 dev-zy23
// See LICENSE for terms and NOTICE for the project license statement.

import AppKit
import CoreGraphics
import XCTest
@testable import VisualLibraryApp

@MainActor
final class PageSwipeRoutingTests: XCTestCase {
    /// Build native event fixtures without posting input to the OS or opening a window.
    private func scroll(_ delta: Int32, time: Double, phase: CGScrollPhase? = nil,
                        momentum: CGMomentumScrollPhase = .none) throws -> NSEvent {
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel,
            wheelCount: 2, wheel1: 0, wheel2: delta, wheel3: 0))
        event.timestamp = UInt64(time * 1_000_000_000)
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase?.rawValue ?? 0))
        event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: Int64(momentum.rawValue))
        return try XCTUnwrap(NSEvent(cgEvent: event))
    }

    private func preview(_ navigation: LocalPageSwipeNavigation, onPage: @escaping (Int) -> Void) -> AdaptivePreviewScrollView {
        _ = NSApplication.shared
        let view = AdaptivePreviewScrollView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        view.contentView = CenteringClipView()
        view.documentView = view.assetImageView
        view.assetImageView.frame = NSRect(x: 0, y: 0, width: 640, height: 480)
        view.assetImageView.bounds = view.assetImageView.frame
        view.contentView.bounds = NSRect(x: 0, y: 0, width: 800, height: 600)
        view.pageNavigation = navigation
        view.onPage = onPage
        return view
    }

    func testNativeTrackpadSequencePagesOnceAndIgnoresMomentum() throws {
        var offsets: [Int] = []
        let view = preview(LocalPageSwipeNavigation()) { offsets.append($0) }
        let began = try scroll(0, time: 10, phase: .began)
        XCTAssertTrue(began.hasPreciseScrollingDeltas)
        XCTAssertTrue(began.phase.contains(.began))
        XCTAssertTrue(view.wantsScrollEventsForSwipeTracking(on: .horizontal))
        XCTAssertFalse(view.wantsScrollEventsForSwipeTracking(on: .vertical))
        view.scrollWheel(with: began)
        let moved = try scroll(110, time: 10.1, phase: .changed)
        view.scrollWheel(with: moved)
        XCTAssertTrue(offsets.isEmpty, "Trackpad gestures commit only after the fingers lift")
        view.scrollWheel(with: try scroll(0, time: 10.2, phase: .ended))
        XCTAssertEqual(offsets, [moved.isDirectionInvertedFromDevice ? -1 : 1])
        view.scrollWheel(with: try scroll(150, time: 10.3, momentum: .begin))
        view.scrollWheel(with: try scroll(100, time: 10.4, momentum: CGMomentumScrollPhase(rawValue: 2)!))
        XCTAssertEqual(offsets.count, 1)
    }

    func testHorizontalOverflowKeepsScrollingInsteadOfPaging() throws {
        var offsets: [Int] = []
        let view = preview(LocalPageSwipeNavigation()) { offsets.append($0) }
        view.allowsMagnification = true
        view.minMagnification = 0.01
        view.maxMagnification = 16
        view.setMagnification(3, centeredAt: NSPoint(x: 320, y: 240))
        XCTAssertFalse(view.wantsScrollEventsForSwipeTracking(on: .horizontal))
        view.scrollWheel(with: try scroll(0, time: 20, phase: .began))
        view.scrollWheel(with: try scroll(150, time: 20.1, phase: .changed))
        view.scrollWheel(with: try scroll(0, time: 20.2, phase: .ended))
        XCTAssertTrue(offsets.isEmpty)
    }

    func testUnphasedMouseGestureSurvivesRecreatedImageView() throws {
        var offsets: [Int] = []
        let navigation = LocalPageSwipeNavigation()
        let oldView = preview(navigation) { offsets.append($0) }
        oldView.scrollWheel(with: try scroll(110, time: 30))
        XCTAssertEqual(offsets.count, 1)
        let nextView = preview(navigation) { offsets.append($0) }
        nextView.scrollWheel(with: try scroll(130, time: 30.1))
        XCTAssertEqual(offsets.count, 1, "Loading a new photo must not restart the same mouse gesture")
        nextView.scrollWheel(with: try scroll(-110, time: 30.6))
        XCTAssertEqual(offsets.count, 2)
        XCTAssertEqual(offsets[0], -offsets[1])
    }
}
