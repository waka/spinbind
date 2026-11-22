// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "HogeApp",
    dependencies: [.package(path: "../../bindings/swift/HogeCore")],
    targets: [.executableTarget(name: "HogeApp", dependencies: [.product(name: "HogeCore", package: "HogeCore")])]
)
