// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SpaceTree",
    platforms: [.macOS("26.0")],
    targets: [
        .executableTarget(
            name: "SpaceTree",
            path: "Sources/SpaceTree",
            exclude: ["Resources"],   // .lproj files are copied into the app bundle by scripts/build.sh
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [.linkedFramework("QuickLookUI")]
        ),
        .testTarget(
            name: "SpaceTreeTests",
            dependencies: ["SpaceTree"],
            path: "Tests/SpaceTreeTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
