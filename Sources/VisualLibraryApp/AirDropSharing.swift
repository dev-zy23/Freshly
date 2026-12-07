// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 dev-zy23
// See LICENSE for terms and NOTICE for the project license statement.

import AppKit
import Foundation

enum AirDropSharingError: LocalizedError, Equatable {
    case emptySelection
    case invalidFile(String)
    case unavailable
    case alreadySharing
    case cancelled

    var errorDescription: String? {
        switch self {
        case .emptySelection: return "请先选择要隔空投送的素材。"
        case .invalidFile(let name): return "无法读取原文件「\(name)」，请确认文件仍在素材库中。"
        case .unavailable: return "当前无法使用隔空投送，请检查系统的 Wi-Fi、蓝牙及隔空投送设置。"
        case .alreadySharing: return "隔空投送窗口已打开，请先完成或取消当前投送。"
        case .cancelled: return nil
        }
    }

    static func isCancellation(_ error: Error) -> Bool {
        if (error as? Self) == .cancelled { return true }
        let value = error as NSError
        return (value.domain == NSCocoaErrorDomain && value.code == NSUserCancelledError)
            || (value.domain == NSOSStatusErrorDomain && value.code == -128)
    }
}

/// The backend boundary keeps unit tests from opening discovery windows or sending files.
@MainActor
protocol AirDropSharingService: AnyObject {
    func canPerform(urls: [URL]) -> Bool
    func perform(urls: [URL], from window: NSWindow?, completion: @escaping (Result<Void, Error>) -> Void)
}

/// Owns one native sharing session until macOS reports success, failure, or cancellation.
/// Only file URLs are handed to the system; originals are never read into memory or copied.
@MainActor
final class AirDropSharingController {
    static let shared = AirDropSharingController()

    private struct Session {
        let id: UUID
        let service: AirDropSharingService
    }
    private let makeService: @MainActor () -> AirDropSharingService?
    private var session: Session?
    var isSharing: Bool { session != nil }

    init(makeService: (@MainActor () -> AirDropSharingService?)? = nil) {
        self.makeService = makeService ?? { NativeAirDropSharingService(serviceName: .sendViaAirDrop) }
    }

    func send(urls: [URL], from window: NSWindow? = nil, completion: @escaping (Result<Void, Error>) -> Void) {
        guard session == nil else { completion(.failure(AirDropSharingError.alreadySharing)); return }
        let files: [URL]
        do { files = try Self.localFiles(urls) }
        catch { completion(.failure(error)); return }
        guard let service = makeService(), service.canPerform(urls: files) else {
            completion(.failure(AirDropSharingError.unavailable)); return
        }
        let id = UUID()
        session = Session(id: id, service: service)
        service.perform(urls: files, from: window) { [weak self] result in
            guard let self, self.session?.id == id else { return }
            self.session = nil
            if case .failure(let error) = result, AirDropSharingError.isCancellation(error) {
                completion(.failure(AirDropSharingError.cancelled))
            } else { completion(result) }
        }
    }

    private static func localFiles(_ urls: [URL]) throws -> [URL] {
        guard !urls.isEmpty else { throw AirDropSharingError.emptySelection }
        var seen = Set<URL>()
        var result: [URL] = []
        for url in urls {
            guard url.isFileURL else { throw AirDropSharingError.invalidFile(url.lastPathComponent) }
            let file = url.standardizedFileURL.resolvingSymlinksInPath()
            let values = try? file.resourceValues(forKeys: [.isRegularFileKey])
            guard values?.isRegularFile == true, FileManager.default.isReadableFile(atPath: file.path) else {
                throw AirDropSharingError.invalidFile(url.lastPathComponent)
            }
            if seen.insert(file).inserted { result.append(file) }
        }
        return result
    }
}

/// Watches the concrete window created by this request, rather than relying on
/// focus changes: AirDrop does not consistently report discovery cancellation.
/// Notifications are local to this process and exist only for one share session.
@MainActor
final class AirDropPresentationObserver {
    private let knownWindows: Set<ObjectIdentifier>
    private let notifications: AirDropWindowNotifications
    private weak var sourceWindow: NSWindow?
    private weak var presentationWindow: NSWindow?
    private var completion: (() -> Void)?
    private var dismissalScheduled = false

    init(sourceWindow: NSWindow?, existingWindows: [NSWindow],
         center: NotificationCenter = .default, onDismiss: @escaping () -> Void) {
        self.sourceWindow = sourceWindow
        knownWindows = Set(existingWindows.map(ObjectIdentifier.init))
        notifications = AirDropWindowNotifications(center: center)
        completion = onDismiss
        notifications.discovery = center.addObserver(forName: NSWindow.didUpdateNotification, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated { self?.consider(note.object as? NSWindow) }
        }
        notifications.discoveryClose = center.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated { self?.consider(note.object as? NSWindow, closing: true) }
        }
        if let sourceWindow {
            notifications.sourceClose = center.addObserver(forName: NSWindow.willCloseNotification, object: sourceWindow, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.scheduleDismissal() }
            }
        }
    }

    func invalidate() {
        completion = nil
        notifications.invalidate()
        presentationWindow = nil
    }

    private func consider(_ candidate: NSWindow?, closing: Bool = false) {
        guard presentationWindow == nil, completion != nil, let candidate,
              candidate !== sourceWindow, !knownWindows.contains(ObjectIdentifier(candidate)),
              (closing || candidate.isVisible), candidate.canBecomeKey else { return }
        presentationWindow = candidate
        notifications.stopDiscovery()
        if closing { scheduleDismissal(); return }
        notifications.presentationClose = notifications.center.addObserver(forName: NSWindow.willCloseNotification, object: candidate, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleDismissal() }
        }
    }

    private func scheduleDismissal() {
        guard completion != nil, !dismissalScheduled else { return }
        dismissalScheduled = true
        // Native success/failure delegates have priority over the UI-close fallback.
        // This is one deferred action, with no timer or repeated polling.
        DispatchQueue.main.async { [weak self] in
            guard let self, let handler = self.completion else { return }
            self.invalidate()
            handler()
        }
    }
}

private final class AirDropWindowNotifications: @unchecked Sendable {
    let center: NotificationCenter
    var discovery: NSObjectProtocol?
    var discoveryClose: NSObjectProtocol?
    var sourceClose: NSObjectProtocol?
    var presentationClose: NSObjectProtocol?

    init(center: NotificationCenter) { self.center = center }
    func stopDiscovery() {
        if let discovery { center.removeObserver(discovery); self.discovery = nil }
        if let discoveryClose { center.removeObserver(discoveryClose); self.discoveryClose = nil }
    }
    func invalidate() {
        stopDiscovery()
        if let sourceClose { center.removeObserver(sourceClose); self.sourceClose = nil }
        if let presentationClose { center.removeObserver(presentationClose); self.presentationClose = nil }
    }
    deinit { invalidate() }
}

@MainActor
private final class NativeAirDropSharingService: NSObject, AirDropSharingService, NSSharingServiceDelegate {
    private let service: NSSharingService
    private weak var sourceWindow: NSWindow?
    private var completion: ((Result<Void, Error>) -> Void)?
    private var presentation: AirDropPresentationObserver?

    init?(serviceName: NSSharingService.Name) {
        guard let service = NSSharingService(named: serviceName) else { return nil }
        self.service = service
        super.init()
    }

    func canPerform(urls: [URL]) -> Bool { service.canPerform(withItems: urls) }

    func perform(urls: [URL], from window: NSWindow?, completion: @escaping (Result<Void, Error>) -> Void) {
        sourceWindow = window
        self.completion = completion
        service.delegate = self
        presentation = AirDropPresentationObserver(sourceWindow: window, existingWindows: NSApp.windows) { [weak self] in
            self?.finish(.failure(AirDropSharingError.cancelled))
        }
        service.perform(withItems: urls)
    }

    func sharingService(_ sharingService: NSSharingService, sourceWindowForShareItems items: [Any],
                        sharingContentScope: UnsafeMutablePointer<NSSharingService.SharingContentScope>) -> NSWindow? {
        sharingContentScope.pointee = .item
        return sourceWindow
    }

    func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) {
        guard sharingService === service else { return }
        finish(.success(()))
    }

    func sharingService(_ sharingService: NSSharingService, didFailToShareItems items: [Any], error: Error) {
        guard sharingService === service else { return }
        finish(.failure(error))
    }

    private func finish(_ result: Result<Void, Error>) {
        let handler = completion
        completion = nil
        presentation?.invalidate(); presentation = nil
        sourceWindow = nil
        service.delegate = nil
        handler?(result)
    }
}
