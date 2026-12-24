// swift-tools-version: 6.2
import PackageDescription

/// Alfred.app keeps Sparkle.framework in Contents/Frameworks.
let bundledFrameworks: LinkerSetting = .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])

let package = Package(
    name: "Alfred",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "Jarvis", targets: ["Jarvis"]),
        // Native messaging host for the browser extension (Alfred.app/Contents/Helpers/alfred-browser-host).
        .executable(name: "AlfredBrowserHost", targets: ["AlfredBrowserHost"]),
        .library(name: "JarvisCore", targets: ["JarvisCore"])
    ],
    dependencies: [
        // Pure ASR + VAD traits only (`traits: []` drops TTS, Diarizer & the 8 MB Rust xcframework).
        // The `TTS` trait was tried for spoken replies and left out: it builds, but adds about 5 MB
        // to the binary plus a 1 MB resource bundle, and every backend downloads its models on
        // first use (PocketTTS English is about 550 MB). The macOS system voice already gives
        // spoken replies with no download (Audio/SystemVoiceSpeaker.swift).
        .package(url: "https://github.com/FluidInference/FluidAudio.git", from: "0.18.4", traits: []),
        // Signed automatic updates (App/AppUpdater.swift, docs/auto-updates.md). 2.11 is the first version that can
        // refuse every update without a valid EdDSA signature, with no code-signing fallback.
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.11.0")
    ],
    targets: [
        // Foundation only: the browser protocol, framing and local socket, shared by the app and the host.
        .target(
            name: "BrowserBridgeKit",
            path: "Sources/BrowserBridgeKit"
        ),
        .executableTarget(
            name: "AlfredBrowserHost",
            dependencies: ["BrowserBridgeKit"],
            path: "Sources/AlfredBrowserHost"
        ),
        .target(
            name: "JarvisCore",
            dependencies: [
                .product(name: "FluidAudio", package: "FluidAudio"),
                .product(name: "Sparkle", package: "Sparkle"),
                "BrowserBridgeKit"
            ],
            path: "Sources/Jarvis",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("Speech"),
                .linkedFramework("CoreML"),
                .linkedFramework("Accelerate"),
                .linkedFramework("Vision"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("CoreText"),
                .linkedFramework("VideoToolbox"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("Security"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("Carbon"),
                .linkedFramework("EventKit"),
                .linkedFramework("Contacts")
            ]
        ),
        .executableTarget(
            name: "Jarvis",
            dependencies: ["JarvisCore"],
            path: "Sources/JarvisEntry",
            linkerSettings: [bundledFrameworks]
        ),
        .testTarget(
            name: "JarvisTests",
            dependencies: ["JarvisCore", "BrowserBridgeKit", "AlfredBrowserHost"],
            path: "Tests/JarvisTests"
        )
    ]
)
