// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "BlktApp",
    // iOS bindings require iOS 13.0+ (spinbind Platform::Ios::MIN_VERSION)
    platforms: [.iOS("13.0")],
    dependencies: [.package(path: "../blkt_core/bindings/swift/BlktCore")],
    targets: [.executableTarget(name: "BlktApp", dependencies: [.product(name: "BlktCore", package: "BlktCore")])]
)
