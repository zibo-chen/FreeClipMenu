// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FreeClipMenu",
    defaultLocalization: "zh-Hans",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "FreeClipMenu", targets: ["FreeClipMenu"])],
    targets: [
        .target(name: "FreeClipCore"),
        .executableTarget(name: "FreeClipMenu", dependencies: ["FreeClipCore"],
            resources: [.process("Resources")],
            linkerSettings: [.linkedFramework("IOBluetooth")]),
        .testTarget(name: "FreeClipCoreTests", dependencies: ["FreeClipCore"]),
        .testTarget(name: "FreeClipMenuTests", dependencies: ["FreeClipMenu", "FreeClipCore"])
    ],
    swiftLanguageModes: [.v5]
)
