// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "KeySwitchKit",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "KeySwitchPlatform", targets: ["KeySwitchPlatform"]),
        .library(name: "KeySwitchUI", targets: ["KeySwitchUI"]),
    ],
    targets: [
        .target(name: "KeySwitchCore"),
        .target(name: "KeySwitchPlatform", dependencies: ["KeySwitchCore"]),
        .target(name: "KeySwitchUI", dependencies: ["KeySwitchCore"]),
        .testTarget(name: "KeySwitchCoreTests", dependencies: ["KeySwitchCore"]),
    ],
    swiftLanguageModes: [.v6]
)
