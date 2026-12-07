// swift-tools-version: 6.0
import PackageDescription

// On Linux (the CI runners that run the physics checks) only the headless targets are built: the SwiftUI app is
// macOS-only, and a small `simd` stand-in (linux/simd) replaces Apple's simd. macOS builds the same targets as before.
#if os(Linux)
let simdDep: [Target.Dependency] = ["simd"]
// Glibc's stdout/stderr are mutable globals that Swift 6 mode rejects; the macOS build keeps full Swift 6 checking.
let toolSettings: [SwiftSetting] = [.swiftLanguageMode(.v5)]
let platformTargets: [Target] = [.target(name: "simd", path: "linux/simd")]
#else
let simdDep: [Target.Dependency] = []
let toolSettings: [SwiftSetting] = []
// The app, and MeshCheck (a mesher report tool no CI check runs; its top-level code does not build on Linux yet).
let platformTargets: [Target] = [
    .executableTarget(name: "ImpactLab", dependencies: ["ImpactPhysics", "ImpactGeometry"]),
    .executableTarget(name: "MeshCheck", dependencies: ["ImpactGeometry", "ImpactPhysics"]),
]
#endif

let geometryDeps: [Target.Dependency] = ["CClipper2"] + simdDep
let physicsDeps: [Target.Dependency] = ["ImpactGeometry"] + simdDep
let toolDeps: [Target.Dependency] = ["ImpactPhysics", "ImpactGeometry"] + simdDep
let regressionDeps: [Target.Dependency] = ["ImpactPhysics"] + simdDep

let headlessTargets: [Target] = [
    // Clipper2 (Angus Johnson, BSL-1.0) behind a small C interface, for the editor's Cut and Join.
    .target(name: "CClipper2", exclude: ["README.md", "vendor/LICENSE"],
            cxxSettings: [.headerSearchPath("vendor/include")]),
    // Solver-independent geometry: polygon outlines, quality triangle mesher, mesh metrics, advisory notes,
    // polygon booleans (through CClipper2).
    .target(name: "ImpactGeometry", dependencies: geometryDeps),
    .target(name: "ImpactPhysics", dependencies: physicsDeps),
    .executableTarget(name: "ImpactCheck", dependencies: toolDeps, swiftSettings: toolSettings),
    // Measurement harness for tests/regression (reads the solver only through its public API).
    .executableTarget(name: "ImpactRegression", dependencies: regressionDeps, swiftSettings: toolSettings),
    .testTarget(name: "PocketBoundaryTests", dependencies: regressionDeps, path: "tests/PocketBoundaryTests"),
]

let package = Package(
    name: "ImpactLab",
    platforms: [.macOS(.v14)],
    targets: headlessTargets + platformTargets,
    cxxLanguageStandard: .cxx17
)
