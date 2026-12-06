// swift-tools-version:5.9
// Standalone research prototype. Not part of the Impact Lab app and not
// referenced by the root Package.swift. Foundation only.
import PackageDescription

let package = Package(
    name: "GasProto",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "GasProto", path: "Sources/GasProto")
    ]
)
