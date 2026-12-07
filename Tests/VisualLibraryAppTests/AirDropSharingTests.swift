// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 dev-zy23
// See LICENSE for terms and NOTICE for the project license statement.

import AppKit
import Foundation
import XCTest
@testable import VisualLibraryApp

@MainActor
final class AirDropSharingTests: XCTestCase {
    private func file(_ name: String = "image.png") throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("AirDropSharingTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent(name)
        try Data("synthetic local media".utf8).write(to: url)
        return url.resolvingSymlinksInPath()
    }

    func testSharesAllSelectedOriginalURLsOnceWithoutCopyingOrChangingContents() throws {
        let first = try file(), second = try file("music.wav")
        let original = try Data(contentsOf: first)
        let backend = FakeAirDropSharingService()
        let controller = AirDropSharingController(makeService: { backend })
        var completed = 0
        controller.send(urls: [first, second, first]) { result in
            if case .failure(let error) = result { XCTFail(error.localizedDescription) }
            completed += 1
        }
        XCTAssertTrue(controller.isSharing)
        XCTAssertEqual(backend.checkedURLs, [first, second])
        XCTAssertEqual(backend.performedURLs, [first, second])
        XCTAssertEqual(completed, 0)
        backend.finish(.success(()))
        XCTAssertEqual(completed, 1)
        XCTAssertFalse(controller.isSharing)
        XCTAssertEqual(try Data(contentsOf: first), original)
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))
    }

    func testRejectsEmptyRemoteMissingAndDirectorySelectionsBeforeCreatingAService() throws {
        let valid = try file()
        var creations = 0
        let controller = AirDropSharingController(makeService: { creations += 1; return FakeAirDropSharingService() })
        for selection in [[], [URL(string: "https://example.invalid/image.png")!],
                          [valid, valid.appendingPathExtension("missing")], [valid.deletingLastPathComponent()]] {
            var failure: Error?
            controller.send(urls: selection) { if case .failure(let error) = $0 { failure = error } }
            XCTAssertNotNil(failure)
            XCTAssertFalse(controller.isSharing)
        }
        XCTAssertEqual(creations, 0)
    }

    func testUnavailableServiceNeverPerformsAndCanRetry() throws {
        let file = try file()
        let backend = FakeAirDropSharingService()
        backend.available = false
        let controller = AirDropSharingController(makeService: { backend })
        var failure: Error?
        controller.send(urls: [file]) { if case .failure(let error) = $0 { failure = error } }
        XCTAssertEqual(failure as? AirDropSharingError, .unavailable)
        XCTAssertNil(backend.performedURLs)
        XCTAssertFalse(controller.isSharing)
        backend.available = true
        controller.send(urls: [file]) { _ in }
        XCTAssertTrue(controller.isSharing)
        backend.finish(.success(()))
    }

    func testOverlappingRequestDoesNotReplaceTheActiveSessionAndCancellationAllowsRetry() throws {
        let first = try file(), second = try file("other.mov")
        let backend = FakeAirDropSharingService()
        let controller = AirDropSharingController(makeService: { backend })
        var firstFailure: Error?, secondFailure: Error?
        controller.send(urls: [first]) { if case .failure(let error) = $0 { firstFailure = error } }
        controller.send(urls: [second]) { if case .failure(let error) = $0 { secondFailure = error } }
        XCTAssertEqual(secondFailure as? AirDropSharingError, .alreadySharing)
        XCTAssertEqual(backend.performedURLs, [first])
        backend.finish(.failure(NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError)))
        XCTAssertEqual(firstFailure as? AirDropSharingError, .cancelled)
        XCTAssertTrue(AirDropSharingError.isCancellation(try XCTUnwrap(firstFailure)))
        XCTAssertFalse(controller.isSharing)
        controller.send(urls: [second]) { _ in }
        XCTAssertEqual(backend.performedURLs, [second])
        backend.finish(.success(()))
    }

    func testSessionRetainsItsBackendUntilCompletionAndIgnoresLateDuplicateCallbacks() throws {
        let file = try file()
        weak var retained: FakeAirDropSharingService?
        let controller = AirDropSharingController(makeService: {
            let backend = FakeAirDropSharingService()
            retained = backend
            return backend
        })
        var completions = 0
        controller.send(urls: [file]) { _ in completions += 1 }
        XCTAssertNotNil(retained)
        let callback = try XCTUnwrap(retained?.completion)
        callback(.success(()))
        XCTAssertNil(retained)
        callback(.failure(NSError(domain: NSCocoaErrorDomain, code: NSFileReadUnknownError)))
        XCTAssertEqual(completions, 1)
        XCTAssertFalse(controller.isSharing)
    }

    func testSystemFailureIsReturnedAndClearsTheActiveSession() throws {
        let file = try file()
        let backend = FakeAirDropSharingService()
        let controller = AirDropSharingController(makeService: { backend })
        var failure: Error?
        controller.send(urls: [file]) { if case .failure(let error) = $0 { failure = error } }
        backend.finish(.failure(NSError(domain: NSCocoaErrorDomain, code: NSFileReadUnknownError)))
        XCTAssertEqual((failure as NSError?)?.code, NSFileReadUnknownError)
        XCTAssertFalse(AirDropSharingError.isCancellation(try XCTUnwrap(failure)))
        XCTAssertFalse(controller.isSharing)
    }

    func testPresentationTracksOnlyANewVisibleInteractiveWindowAndCancelsAfterItsClose() async {
        let center = NotificationCenter()
        let source = OffscreenAirDropWindow(), existing = OffscreenAirDropWindow()
        let hidden = OffscreenAirDropWindow(), decoration = OffscreenAirDropWindow()
        let panel = OffscreenAirDropWindow(), laterWindow = OffscreenAirDropWindow()
        hidden.displayed = false; decoration.interactive = false
        var cancelled = 0
        let observation = AirDropPresentationObserver(sourceWindow: source, existingWindows: [source, existing], center: center) { cancelled += 1 }
        for window in [source, existing, hidden, decoration] {
            center.post(name: NSWindow.didUpdateNotification, object: window)
        }
        center.post(name: NSWindow.willCloseNotification, object: existing)
        center.post(name: NSWindow.willCloseNotification, object: decoration)
        await nextMainQueueTurn()
        XCTAssertEqual(cancelled, 0)
        center.post(name: NSWindow.didUpdateNotification, object: panel)
        center.post(name: NSWindow.didUpdateNotification, object: laterWindow)
        center.post(name: NSWindow.willCloseNotification, object: laterWindow)
        center.post(name: NSWindow.willCloseNotification, object: hidden)
        await nextMainQueueTurn()
        XCTAssertEqual(cancelled, 0)
        center.post(name: NSWindow.willCloseNotification, object: panel)
        XCTAssertEqual(cancelled, 0, "Closing must allow native delegate callbacks to finish first")
        await nextMainQueueTurn()
        XCTAssertEqual(cancelled, 1)
        center.post(name: NSWindow.willCloseNotification, object: panel)
        await nextMainQueueTurn()
        XCTAssertEqual(cancelled, 1)
        withExtendedLifetime(observation) {}
    }

    func testClosingUnseenInteractivePresentationCancelsWithoutAnUpdateNotification() async {
        let center = NotificationCenter()
        let source = OffscreenAirDropWindow(), decoration = OffscreenAirDropWindow(), panel = OffscreenAirDropWindow()
        decoration.interactive = false
        panel.displayed = false
        var cancelled = 0
        let observation = AirDropPresentationObserver(sourceWindow: source, existingWindows: [source], center: center) { cancelled += 1 }
        center.post(name: NSWindow.willCloseNotification, object: decoration)
        await nextMainQueueTurn()
        XCTAssertEqual(cancelled, 0)
        center.post(name: NSWindow.willCloseNotification, object: panel)
        XCTAssertEqual(cancelled, 0)
        await nextMainQueueTurn()
        XCTAssertEqual(cancelled, 1)
        withExtendedLifetime(observation) {}
    }

    func testNativeCompletionInvalidatesQueuedCloseFallbackAndObservers() async {
        let center = NotificationCenter()
        let source = OffscreenAirDropWindow(), panel = OffscreenAirDropWindow()
        var cancelled = 0
        let observation = AirDropPresentationObserver(sourceWindow: source, existingWindows: [source], center: center) { cancelled += 1 }
        center.post(name: NSWindow.didUpdateNotification, object: panel)
        center.post(name: NSWindow.willCloseNotification, object: panel)
        observation.invalidate()
        await nextMainQueueTurn()
        XCTAssertEqual(cancelled, 0)
        center.post(name: NSWindow.willCloseNotification, object: source)
        center.post(name: NSWindow.didUpdateNotification, object: OffscreenAirDropWindow())
        await nextMainQueueTurn()
        XCTAssertEqual(cancelled, 0)
    }

    func testClosingSourceBeforePresentationAppearsEndsThePendingSession() async {
        let center = NotificationCenter()
        let source = OffscreenAirDropWindow()
        var cancelled = 0
        let observation = AirDropPresentationObserver(sourceWindow: source, existingWindows: [source], center: center) { cancelled += 1 }
        center.post(name: NSWindow.willCloseNotification, object: source)
        await nextMainQueueTurn()
        XCTAssertEqual(cancelled, 1)
        center.post(name: NSWindow.willCloseNotification, object: source)
        await nextMainQueueTurn()
        XCTAssertEqual(cancelled, 1)
        withExtendedLifetime(observation) {}
    }

    private func nextMainQueueTurn() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }
}

/// Models public window properties without ordering a window on screen or posting input.
@MainActor
private final class OffscreenAirDropWindow: NSWindow {
    var displayed = true
    var interactive = true
    override var isVisible: Bool { displayed }
    override var canBecomeKey: Bool { interactive }
    init() {
        _ = NSApplication.shared
        super.init(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
                   styleMask: [.titled], backing: .buffered, defer: true)
        isReleasedWhenClosed = false
    }
}

@MainActor
private final class FakeAirDropSharingService: AirDropSharingService {
    var available = true
    var checkedURLs: [URL]?
    var performedURLs: [URL]?
    var completion: ((Result<Void, Error>) -> Void)?

    func canPerform(urls: [URL]) -> Bool { checkedURLs = urls; return available }
    func perform(urls: [URL], from window: NSWindow?, completion: @escaping (Result<Void, Error>) -> Void) {
        performedURLs = urls
        self.completion = completion
    }
    func finish(_ result: Result<Void, Error>) {
        let callback = completion
        completion = nil
        callback?(result)
    }
}
