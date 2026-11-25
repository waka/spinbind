// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "CbApp",
    // iOS bindings require iOS 13.0+ (spinbind Platform::Ios::MIN_VERSION)
    platforms: [.iOS("13.0")],
    dependencies: [.package(path: "../cb_core/bindings/swift/CbCore")],
    targets: [.executableTarget(name: "CbApp", dependencies: [.product(name: "CbCore", package: "CbCore")])]
)
