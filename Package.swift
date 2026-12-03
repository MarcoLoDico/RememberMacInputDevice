// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RememberMacInputDevice",
    platforms: [.macOS(.v13)],
    targets: [
        // Pure decision logic, kept apart so it can be unit-tested without CoreAudio.
        .target(name: "PinPolicy"),
        .executableTarget(
            name: "RememberMacInputDevice",
            dependencies: ["PinPolicy"]
        ),
        .testTarget(
            name: "PinPolicyTests",
            dependencies: ["PinPolicy"]
        ),
    ]
)
