// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "CbtApp",
    dependencies: [.package(path: "../cbt_core/bindings/swift/CbtCore")],
    targets: [.executableTarget(name: "CbtApp", dependencies: [.product(name: "CbtCore", package: "CbtCore")])]
)
