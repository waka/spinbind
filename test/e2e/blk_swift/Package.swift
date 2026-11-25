// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "BlkApp",
    // iOS bindings require iOS 13.0+ (spinbind Platform::Ios::MIN_VERSION)
    platforms: [.iOS("13.0")],
    dependencies: [.package(path: "../blk_core/bindings/swift/BlkCore")],
    targets: [.executableTarget(name: "BlkApp", dependencies: [.product(name: "BlkCore", package: "BlkCore")])]
)
