// swift-tools-version: 6.0
// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 dev-zy23
// See LICENSE for terms and NOTICE for the project license statement.
import PackageDescription

let package = Package(
    name: "VisualLibrary",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "VisualLibraryCore", targets: ["VisualLibraryCore"]),
        .executable(name: "VisualLibrary", targets: ["VisualLibraryApp"])
    ],
    targets: [
        .systemLibrary(name: "CSQLite"),
        .target(name: "VisualLibraryCore", dependencies: ["CSQLite"]),
        .executableTarget(name: "VisualLibraryApp", dependencies: ["VisualLibraryCore"]),
        .testTarget(name: "VisualLibraryCoreTests", dependencies: ["VisualLibraryCore"]),
        .testTarget(name: "VisualLibraryAppTests", dependencies: ["VisualLibraryApp", "VisualLibraryCore"])
    ],
    swiftLanguageModes: [.v5]
)
