// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "CbApp",
    dependencies: [.package(path: "../cb_core/bindings/swift/CbCore")],
    targets: [.executableTarget(name: "CbApp", dependencies: [.product(name: "CbCore", package: "CbCore")])]
)
