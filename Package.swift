// swift-tools-version: 6.0
import Foundation
import PackageDescription

// Static FFmpeg built by scripts/build-ffmpeg.sh, outside the project folder.
let cache = ProcessInfo.processInfo.environment["VIEBTUNE_BUILD_CACHE"]
    ?? "\(ProcessInfo.processInfo.environment["HOME"] ?? "")/Library/Caches/viebTune-build"
let ffmpeg = "\(cache)/ffmpeg"

let package = Package(
    name: "viebTune",
    platforms: [.macOS("26.0")],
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
            dependencies: ["CAudio"],
            path: "Sources/viebTune",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
