// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "CbtApp",
    // iOS 向けのバインディングは iOS 13.0 以上（spinbind の Platform::Ios::MIN_VERSION）
    platforms: [.iOS("13.0")],
    dependencies: [.package(path: "../cbt_core/bindings/swift/CbtCore")],
    targets: [.executableTarget(name: "CbtApp", dependencies: [.product(name: "CbtCore", package: "CbtCore")])]
)
