// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "KindsApp",
    dependencies: [.package(path: "../kinds_core/bindings/swift/KindsCore")],
    targets: [.executableTarget(name: "KindsApp", dependencies: [.product(name: "KindsCore", package: "KindsCore")])]
)
