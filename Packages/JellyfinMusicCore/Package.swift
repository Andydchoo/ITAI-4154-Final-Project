// swift-tools-version: 6.0
// Tools version 6.0 compiles in the Swift 6 language mode with complete concurrency checking.

import PackageDescription

let package = Package(
    name: "JellyfinMusicCore",
    platforms: [
        .iOS(.v18),
        // macOS is listed only so `swift test` can run the platform-neutral logic on the Mac.
        .macOS(.v15),
    ],
    products: [
        .library(name: "JellyfinMusicCore", targets: ["JellyfinMusicCore"]),
        // Phase 08: what the app shares with its widget extension (the snapshot file, deep
        // links). Small on purpose: the widget links only this, never the database,
        // networking or Keychain code.
        .library(name: "JellyfinMusicShared", targets: ["JellyfinMusicShared"]),
    ],
    targets: [
        .target(name: "JellyfinMusicShared"),
        .target(
            name: "JellyfinMusicCore",
            dependencies: ["JellyfinMusicShared"],
            resources: [.process("Resources")]
        ),
        .testTarget(
            name: "JellyfinMusicCoreTests",
            dependencies: ["JellyfinMusicCore", "JellyfinMusicShared"],
            // Phase 13: small LAME MP3s (one continuous tone cut into parts) for the gapless checks.
            resources: [.copy("Fixtures")]
        ),
    ]
)
