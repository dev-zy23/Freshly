// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 dev-zy23
// See LICENSE for terms and NOTICE for the project license statement.

import AVFoundation
import Foundation
import XCTest
@testable import VisualLibraryApp

@MainActor
final class MusicPlaybackTests: XCTestCase {
    func testLocalMusicLoadsSeeksAndPausesWithoutMutingThePlayer() async throws {
        let url = try wave(seconds: 2)
        let controller = MusicPlaybackController()
        // The generated WAV contains silence; volume zero also keeps tests silent.
        controller.volume = 0
        await controller.load(url, autoplay: false)
        try await waitUntilReady(controller)
        let player = try XCTUnwrap(controller.player)
        XCTAssertFalse(player.isMuted)
        XCTAssertEqual(controller.duration, 2, accuracy: 0.02)
        XCTAssertFalse(controller.playbackRequested)
        XCTAssertEqual(player.rate, 0)

        controller.volume = 2
        XCTAssertEqual(controller.volume, 1)
        XCTAssertEqual(player.volume, 1)
        controller.volume = -1
        XCTAssertEqual(controller.volume, 0)
        XCTAssertEqual(player.volume, 0)
        await controller.seek(to: 0.75)
        XCTAssertEqual(controller.elapsed, 0.75, accuracy: 0.03)
        XCTAssertEqual(player.currentTime().seconds, 0.75, accuracy: 0.03)
        controller.setPlaying(true)
        XCTAssertTrue(controller.playbackRequested)
        controller.setPlaying(false)
        XCTAssertFalse(controller.playbackRequested)
        XCTAssertEqual(player.rate, 0)
        controller.stop()
        XCTAssertNil(player.currentItem)
    }

    func testSwitchingMusicAndStoppingReleaseThePreviousPlayerItem() async throws {
        let firstURL = try wave(seconds: 2)
        let nextURL = try wave(seconds: 1)
        let controller = MusicPlaybackController()
        controller.volume = 0
        await controller.load(firstURL, autoplay: false)
        try await waitUntilReady(controller)
        let previousPlayer = try XCTUnwrap(controller.player)
        await controller.load(nextURL, autoplay: false)
        try await waitUntilReady(controller)
        let nextPlayer = try XCTUnwrap(controller.player)
        XCTAssertFalse(previousPlayer === nextPlayer)
        XCTAssertNil(previousPlayer.currentItem)
        XCTAssertEqual(previousPlayer.rate, 0)
        XCTAssertEqual(controller.url, nextURL)
        XCTAssertEqual(controller.duration, 1, accuracy: 0.02)

        controller.stop()
        try await Task.sleep(for: .milliseconds(40))
        XCTAssertNil(nextPlayer.currentItem)
        XCTAssertEqual(nextPlayer.rate, 0)
        XCTAssertNil(controller.player)
        XCTAssertNil(controller.url)
        XCTAssertFalse(controller.isReady)
        XCTAssertFalse(controller.isPlaying)
        XCTAssertFalse(controller.playbackRequested)
    }

    func testStoppingDuringLoadingPreventsLatePlaybackOrReadiness() async throws {
        let url = try wave(seconds: 1)
        let controller = MusicPlaybackController()
        controller.volume = 0
        let task = Task { await controller.load(url, autoplay: false) }
        // Ensure load() entered before stop(); a single yield does not guarantee it.
        while controller.url == nil { await Task.yield() }
        controller.stop()
        await task.value
        try await Task.sleep(for: .milliseconds(40))
        XCTAssertNil(controller.player)
        XCTAssertNil(controller.url)
        XCTAssertFalse(controller.isLoading)
        XCTAssertFalse(controller.isReady)
        XCTAssertFalse(controller.isPlaying)
        XCTAssertFalse(controller.playbackRequested)
    }

    func testMissingRemoteAndMalformedMusicFailWithoutLeavingPlaybackRequested() async throws {
        let controller = MusicPlaybackController()
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("missing-\(UUID().uuidString).wav")
        let malformed = try wave(seconds: 1)
        try Data("this is not audio".utf8).write(to: malformed)
        for url in [missing, URL(string: "https://example.invalid/music.mp3")!, malformed] {
            await controller.load(url, autoplay: true)
            XCTAssertNotNil(controller.error)
            XCTAssertNil(controller.player)
            XCTAssertFalse(controller.isLoading)
            XCTAssertFalse(controller.isReady)
            XCTAssertFalse(controller.isPlaying)
            XCTAssertFalse(controller.playbackRequested)
        }
        controller.stop()
    }

    func testDeallocationCleansTheItemEvenWhenAPlayerIsRetainedElsewhere() async throws {
        let url = try wave(seconds: 1)
        var controller: MusicPlaybackController? = MusicPlaybackController()
        weak var releasedController = controller
        controller?.volume = 0
        await controller?.load(url, autoplay: false)
        try await waitUntilReady(try XCTUnwrap(controller))
        let retainedPlayer = try XCTUnwrap(controller?.player)
        controller = nil
        await Task.yield()
        XCTAssertNil(releasedController)
        XCTAssertNil(retainedPlayer.currentItem)
        XCTAssertEqual(retainedPlayer.rate, 0)
    }

    private func waitUntilReady(_ controller: MusicPlaybackController) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !controller.isReady, controller.error == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertNil(controller.error)
        guard controller.isReady else { throw PlaybackTestError.notReady }
    }

    private func wave(seconds: Int) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("MusicPlaybackTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("silence.wav")
        let sampleRate: UInt32 = 8_000
        let byteCount = UInt32(seconds) * sampleRate * 2
        var data = Data()
        func ascii(_ value: String) { data.append(contentsOf: value.utf8) }
        func number<T: FixedWidthInteger>(_ value: T) {
            var little = value.littleEndian
            withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
        }
        ascii("RIFF"); number(UInt32(36) + byteCount); ascii("WAVEfmt ")
        number(UInt32(16)); number(UInt16(1)); number(UInt16(1))
        number(sampleRate); number(sampleRate * 2); number(UInt16(2)); number(UInt16(16))
        ascii("data"); number(byteCount); data.append(Data(count: Int(byteCount)))
        try data.write(to: url)
        return url
    }

    private enum PlaybackTestError: Error { case notReady }
}
