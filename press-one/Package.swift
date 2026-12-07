// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "press-one",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "press-one",
            path: "Sources/press-one",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("ApplicationServices"),
            ]
        )
    ]
)
