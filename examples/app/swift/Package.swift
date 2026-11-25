// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "HogeApp",
    // iOS bindings require iOS 13.0+ (spinbind Platform::Ios::MIN_VERSION)
    platforms: [.iOS("13.0")],
    dependencies: [.package(path: "../../bindings/swift/HogeCore")],
    targets: [.executableTarget(name: "HogeApp", dependencies: [.product(name: "HogeCore", package: "HogeCore")])]
)
