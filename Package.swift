// swift-tools-version: 6.0
import PackageDescription

var dependencies: [Package.Dependency] = [
    .package(url: "https://github.com/weichsel/ZIPFoundation.git", from: "0.9.21"),
]

var targets: [Target] = [
    .target(
        name: "ShtrafinatorCore",
        dependencies: [.product(name: "ZIPFoundation", package: "ZIPFoundation")]
    ),
    .testTarget(
        name: "ShtrafinatorCoreTests",
        dependencies: ["ShtrafinatorCore"],
        resources: [.copy("Fixtures")]
    ),
]

// SwiftUI-приложение собирается только на macOS; ядро и тесты — везде (CI гоняет их и на Linux).
#if os(macOS)
dependencies.append(.package(url: "https://github.com/sparkle-project/Sparkle.git", exact: "2.11.0"))
targets.append(
    .executableTarget(
        name: "Shtrafinator",
        dependencies: ["ShtrafinatorCore", .product(name: "Sparkle", package: "Sparkle")],
        swiftSettings: [.swiftLanguageMode(.v5)],
        linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
    )
)
#endif

let package = Package(
    name: "Shtrafinator",
    defaultLocalization: "ru",
    platforms: [.macOS(.v14)],
    dependencies: dependencies,
    targets: targets
)
