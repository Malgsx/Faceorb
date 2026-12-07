// swift-tools-version:5.10
import PackageDescription

// FaceOrbCore and FaceOrbWeb are plain Swift (builds and tests on Linux too).
// FaceOrbKit + the FaceOrb app need macOS (Vision, CoreML, AppKit, SwiftUI).
var products: [Product] = [
    .library(name: "FaceOrbCore", targets: ["FaceOrbCore"]),
    .library(name: "FaceOrbWeb", targets: ["FaceOrbWeb"]),
    .executable(name: "faceorb-sim", targets: ["faceorb-sim"]),
]
var dependencies: [Package.Dependency] = []
var targets: [Target] = [
    .target(name: "FaceOrbCore"),
    .target(name: "FaceOrbWeb", dependencies: ["FaceOrbCore"]),
    .executableTarget(name: "faceorb-sim", dependencies: ["FaceOrbCore", "FaceOrbWeb"]),
    .testTarget(name: "FaceOrbCoreTests", dependencies: ["FaceOrbCore", "FaceOrbWeb"], resources: [.copy("Fixtures")]),
]

#if os(macOS)
products.append(.executable(name: "FaceOrb", targets: ["FaceOrb"]))
targets += [
    .target(name: "FaceOrbKit", dependencies: ["FaceOrbCore"]),
    .executableTarget(name: "FaceOrb", dependencies: ["FaceOrbCore", "FaceOrbKit", "FaceOrbWeb"]),
]
#endif

let package = Package(
    name: "FaceOrb",
    platforms: [.macOS(.v14)],
    products: products,
    dependencies: dependencies,
    targets: targets
)
