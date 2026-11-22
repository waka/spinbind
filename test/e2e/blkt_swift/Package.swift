// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "BlktApp",
    dependencies: [.package(path: "../blkt_core/bindings/swift/BlktCore")],
    targets: [.executableTarget(name: "BlktApp", dependencies: [.product(name: "BlktCore", package: "BlktCore")])]
)
