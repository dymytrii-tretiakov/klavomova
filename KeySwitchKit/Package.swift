// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "KeySwitchKit",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "KeySwitchPlatform", targets: ["KeySwitchPlatform"]),
        .library(name: "KeySwitchUI", targets: ["KeySwitchUI"]),
        .executable(name: "LayoutCalibration", targets: ["LayoutCalibration"]),
    ],
    targets: [
        .target(name: "KeySwitchCore"),
        .target(name: "KeySwitchPlatform", dependencies: ["KeySwitchCore"]),
        .target(name: "KeySwitchUI", dependencies: ["KeySwitchCore"]),
        .executableTarget(name: "LayoutCalibration", dependencies: ["KeySwitchCore", "KeySwitchPlatform"]),
        .testTarget(name: "KeySwitchCoreTests", dependencies: ["KeySwitchCore"]),
        .testTarget(name: "KeySwitchPlatformTests", dependencies: ["KeySwitchCore", "KeySwitchPlatform"]),
        .testTarget(name: "KeySwitchUITests", dependencies: ["KeySwitchUI"]),
        .testTarget(name: "LayoutCalibrationTests", dependencies: ["LayoutCalibration", "KeySwitchCore"]),
    ],
    swiftLanguageModes: [.v6]
)
