// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "BlkApp",
    dependencies: [.package(path: "../blk_core/bindings/swift/BlkCore")],
    targets: [.executableTarget(name: "BlkApp", dependencies: [.product(name: "BlkCore", package: "BlkCore")])]
)
