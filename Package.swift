// swift-tools-version: 6.0
import Foundation
import PackageDescription

// Static FFmpeg built by scripts/build-ffmpeg.sh, outside the project folder.
let cache = ProcessInfo.processInfo.environment["VIEBTUNE_BUILD_CACHE"]
    ?? "\(ProcessInfo.processInfo.environment["HOME"] ?? "")/Library/Caches/viebTune-build"
let ffmpeg = "\(cache)/ffmpeg"
// VIEBTUNE_DEV=1: with the pretend servers and checks of DevTools.swift. VIEBTUNE_STORE=1: as in the App Store.
let conditions = [("VIEBTUNE_DEV", "DEV"), ("VIEBTUNE_STORE", "STORE")].filter { ProcessInfo.processInfo.environment[$0.0] == "1" }.map { SwiftSetting.define($0.1) }
let isStore = ProcessInfo.processInfo.environment["VIEBTUNE_STORE"] == "1"

let package = Package(
    name: "viebTune",
    platforms: [.macOS("26.0")],
    dependencies: [
        // Updates for the Mac app.
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.9.0"),
    ],
    targets: [
        .target(
            name: "CAudio",
            path: "Sources/CAudio",
            cSettings: [.unsafeFlags(["-O2", "-I\(ffmpeg)/include"])],
            linkerSettings: [
                .unsafeFlags(["-L\(ffmpeg)/lib"]),
                .linkedLibrary("avformat"), .linkedLibrary("avcodec"),
                .linkedLibrary("swresample"), .linkedLibrary("avutil"),
            ]
        ),
        .executableTarget(
            name: "viebTune",
            dependencies: ["CAudio"] + (isStore ? [] : [.product(name: "Sparkle", package: "Sparkle")]),
            path: "Sources/viebTune",
            swiftSettings: [.swiftLanguageMode(.v5)] + conditions,
            // Sparkle.framework is inside the app.
            linkerSettings: isStore ? [] : [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
    ]
)
