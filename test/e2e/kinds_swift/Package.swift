// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "KindsApp",
    // iOS bindings require iOS 13.0+ (spinbind Platform::Ios::MIN_VERSION)
    platforms: [.iOS("13.0")],
    dependencies: [.package(path: "../kinds_core/bindings/swift/KindsCore")],
    targets: [.executableTarget(name: "KindsApp", dependencies: [.product(name: "KindsCore", package: "KindsCore")])]
)
