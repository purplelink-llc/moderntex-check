// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "moderntex-check",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "moderntex-check", targets: ["moderntex-check"])],
    targets: [
        .target(name: "ModernTexCore", path: "Sources/ModernTexCore"),
        .target(name: "ModernTexCheckKit", dependencies: ["ModernTexCore"], path: "Sources/ModernTexCheckKit"),
        .executableTarget(name: "moderntex-check", dependencies: ["ModernTexCheckKit"], path: "Sources/moderntex-check"),
        .testTarget(
            name: "ModernTexCheckTests",
            dependencies: ["ModernTexCheckKit", "ModernTexCore", "moderntex-check"],
            path: "Tests/ModernTexCheckTests"
        ),
    ]
)
