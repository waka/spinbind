// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ThrApp",
    dependencies: [.package(path: "../thr_core/bindings/swift/ThrCore")],
    targets: [.executableTarget(name: "ThrApp", dependencies: [.product(name: "ThrCore", package: "ThrCore")])]
)
