// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Almanac",
    platforms: [.macOS(.v15)],
    targets: [
        // Pure logic: date maths, event layout, weather parsing. No UI, fully testable.
        .target(name: "AlmanacCore"),
        // The date icon, also compiled into the Dock plug-in.
        .target(name: "DockIcon"),
        // The SwiftUI app. Use scripts/build-app.sh to get a signed .app bundle.
        .executableTarget(name: "Almanac", dependencies: ["AlmanacCore", "DockIcon"]),
        .testTarget(name: "AlmanacCoreTests", dependencies: ["AlmanacCore"]),
        .testTarget(name: "AlmanacTests", dependencies: ["Almanac", "DockIcon"]),
    ],
    swiftLanguageModes: [.v5]
)
