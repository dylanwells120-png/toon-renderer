// swift-tools-version: 5.10
// ToonRenderer: a small stylized (toon/cel) renderer for macOS + Metal.
//
// On Linux only ToonCore and its tests are built, so the pure logic can be
// tested anywhere. On macOS the Metal renderer and the app are built too.

import PackageDescription

var products: [Product] = [
    .library(name: "ToonCore", targets: ["ToonCore"]),
]

var targets: [Target] = [
    .target(name: "ToonCore", path: "Sources/ToonCore"),
    .testTarget(name: "ToonCoreTests", dependencies: ["ToonCore"], path: "Tests/ToonCoreTests"),
]

#if os(macOS)
products += [
    .library(name: "ToonMetal", targets: ["ToonMetal"]),
    .executable(name: "ToonRenderer", targets: ["ToonRenderer"]),
]
targets += [
    .target(name: "ToonMetal", dependencies: ["ToonCore"], path: "Sources/ToonMetal"),
    .executableTarget(name: "ToonRenderer", dependencies: ["ToonCore", "ToonMetal"], path: "Sources/ToonRenderer"),
]
#endif

let package = Package(
    name: "ToonRenderer",
    platforms: [
        .macOS(.v14),
    ],
    products: products,
    targets: targets
)
