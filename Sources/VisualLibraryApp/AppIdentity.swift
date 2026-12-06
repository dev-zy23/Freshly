// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 dev-zy23
// See LICENSE for terms and NOTICE for the project license statement.

import Foundation

/// User-facing identity comes from the bundle, independently of technical names.
enum AppIdentity {
    static let displayName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
        ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String
        ?? "Visual Library"
    static let bundleIdentifier = Bundle.main.bundleIdentifier ?? "dev.zy23.visual-library"
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development"
    static var isUIValidationBuild: Bool {
        bundleIdentifier.hasSuffix(".ui-check") && Bundle.main.object(forInfoDictionaryKey: "UIValidationBuild") as? Bool == true
    }

    /// Validation builds use their own sandbox container and bundled synthetic media.
    static var uiCheckLibrary: URL? {
        guard isUIValidationBuild else { return nil }
        let fm = FileManager.default
        let root = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("UIValidationLibrary", isDirectory: true)
        if !fm.fileExists(atPath: root.path),
           let fixtures = Bundle.main.resourceURL?.appendingPathComponent("UIValidationFixtures") {
            do {
                try fm.createDirectory(at: root.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.copyItem(at: fixtures, to: root)
            } catch { return nil }
        }
        return root
    }
}
