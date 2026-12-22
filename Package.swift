// swift-tools-version: 5.10
// ToonRenderer: a small stylized (toon/cel) renderer for macOS + Metal.
//
// On Linux only ToonCore and its tests are built, so the pure logic can be
// tested anywhere. On macOS the Metal renderer and the app are built too.

import PackageDescription

var products: [Product] = [
    .library(name: "ToonCore", targets: ["ToonCore"]),
]

var dependencies: [Package.Dependency] = []
var targets: [Target] = [
    .target(name: "ToonCore", path: "Sources/ToonCore"),
    .testTarget(name: "ToonCoreTests", dependencies: ["ToonCore"], path: "Tests/ToonCoreTests"),
]

#if os(macOS)
dependencies.append(
    .package(url: "https://github.com/modelcontextprotocol/swift-sdk.git", from: "0.12.1")
)
products += [
    .library(name: "ToonMetal", targets: ["ToonMetal"]),
    .executable(name: "ToonRenderer", targets: ["ToonRenderer"]),
    .executable(name: "ToonStudioMCP", targets: ["ToonStudioMCP"]),
    .executable(name: "ToonInstaller", targets: ["ToonInstaller"]),
]
targets += [
    .target(name: "ToonMetal", dependencies: ["ToonCore"], path: "Sources/ToonMetal"),
    .target(name: "StudioMCPBridge", path: "Sources/StudioMCPBridge"),
    .executableTarget(
        name: "ToonRenderer",
        dependencies: ["ToonCore", "ToonMetal", "StudioMCPBridge", "ToonInstallerCore"],
        path: "Sources/ToonRenderer"
    ),
    .target(name: "ToonInstallerCore", path: "Sources/ToonInstallerCore"),
    .executableTarget(
        name: "ToonInstaller",
        dependencies: ["ToonInstallerCore"],
        path: "Sources/ToonInstaller"
    ),
    .testTarget(
        name: "ToonInstallerCoreTests",
        dependencies: ["ToonInstallerCore"],
        path: "Tests/ToonInstallerCoreTests"
    ),
    .executableTarget(
        name: "ToonStudioMCP",
        dependencies: [
            "ToonCore",
            "ToonMetal",
            "StudioMCPBridge",
            .product(name: "MCP", package: "swift-sdk"),
        ],
        path: "Sources/ToonStudioMCP"
    ),
    .testTarget(
        name: "StudioMCPBridgeTests",
        dependencies: ["StudioMCPBridge"],
        path: "Tests/StudioMCPBridgeTests"
    ),
    .testTarget(
        name: "ToonStudioMCPTests",
        dependencies: ["ToonStudioMCP", "ToonCore"],
        path: "Tests/ToonStudioMCPTests"
    ),
    .testTarget(
        name: "ToonMetalTests",
        dependencies: ["ToonMetal", "ToonCore"],
        path: "Tests/ToonMetalTests"
    ),
]
#endif

let package = Package(
    name: "ToonRenderer",
    platforms: [
        .macOS(.v14),
    ],
    products: products,
    dependencies: dependencies,
    targets: targets
)
