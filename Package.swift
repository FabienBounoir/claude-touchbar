// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ClaudeTouchBar",
    platforms: [.macOS(.v13)],
    targets: [
        // Objective-C bridge to the private Touch Bar SPI.
        .target(
            name: "DFRSupport",
            linkerSettings: [
                .unsafeFlags([
                    "-F", "/System/Library/PrivateFrameworks",
                    "-framework", "DFRFoundation",
                ])
            ]
        ),
        // The menu-bar agent app that renders the Touch Bar.
        .executableTarget(
            name: "ClaudeTouchBar",
            dependencies: ["DFRSupport"],
            linkerSettings: [
                .unsafeFlags([
                    "-F", "/System/Library/PrivateFrameworks",
                    "-framework", "DFRFoundation",
                ])
            ]
        ),
        // Standalone helper printing frontmost-window JSON.
        .executableTarget(
            name: "GetFrontmostWindow"
        ),
    ]
)
