// swift-tools-version: 6.0
// The app's name lives in Sources/DecanterCore/AppInfo.swift (and APP_NAME in build.sh).
import PackageDescription

let package = Package(
    name: "Decanter",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Decanter", targets: ["Decanter"]),
        .library(name: "DecanterCore", targets: ["DecanterCore"]),
    ],
    targets: [
        .target(name: "DecanterCore"),
        .executableTarget(name: "Decanter", dependencies: ["DecanterCore"]),
        .testTarget(name: "DecanterCoreTests", dependencies: ["DecanterCore"]),
    ],
    swiftLanguageModes: [.v6]
)
