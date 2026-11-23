// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "CbApp",
    // iOS 向けのバインディングは iOS 13.0 以上（spinbind の Platform::Ios::MIN_VERSION）
    platforms: [.iOS("13.0")],
    dependencies: [.package(path: "../cb_core/bindings/swift/CbCore")],
    targets: [.executableTarget(name: "CbApp", dependencies: [.product(name: "CbCore", package: "CbCore")])]
)
