// swift-tools-version: 6.2
import PackageDescription

let strict: [SwiftSetting] = [.treatAllWarnings(as: .error)]

let package = Package(
    name: "TraffbildCore",
    platforms: [.iOS("27.0"), .macOS("27.0")],
    products: [
        .library(name: "TraffbildCore", targets: ["TraffbildCore"]),
    ],
    targets: [
        .target(name: "TraffbildCore", swiftSettings: strict),
        .testTarget(
            name: "TraffbildCoreTests",
            dependencies: ["TraffbildCore"],
            resources: [.copy("Resources")],
            swiftSettings: strict
        ),
    ]
)
