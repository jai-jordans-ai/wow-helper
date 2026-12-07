// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "trade-click",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "trade-click",
            path: "Sources/trade-click",
            linkerSettings: [
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("Vision"),
                .linkedFramework("AppKit"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("ApplicationServices"),
            ]
        )
    ]
)
