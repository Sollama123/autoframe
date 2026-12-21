// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "AutoFrame",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "AutoFrame",
            path: "Sources/AutoFrame",
            linkerSettings: [
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("AppKit"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("ApplicationServices"),
            ]
        ),
        .testTarget(
            name: "AutoFrameTests",
            dependencies: ["AutoFrame"],
            path: "Tests/AutoFrameTests"
        ),
    ]
)
