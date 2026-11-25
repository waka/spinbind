// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ConcApp",
    // iOS bindings require iOS 13.0+ (spinbind Platform::Ios::MIN_VERSION)
    platforms: [.iOS("13.0")],
    dependencies: [.package(path: "../conc_core/bindings/swift/ConcCore")],
    targets: [.executableTarget(name: "ConcApp", dependencies: [.product(name: "ConcCore", package: "ConcCore")])]
)
