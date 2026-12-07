// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "bobber-alert",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "bobber-alert",
            path: "Sources/bobber-alert",
            linkerSettings: [
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("AppKit"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("ApplicationServices"),
            ]
        )
    ]
)
