// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ConcApp",
    // iOS 向けのバインディングは iOS 13.0 以上（spinbind の Platform::Ios::MIN_VERSION）
    platforms: [.iOS("13.0")],
    dependencies: [.package(path: "../conc_core/bindings/swift/ConcCore")],
    targets: [.executableTarget(name: "ConcApp", dependencies: [.product(name: "ConcCore", package: "ConcCore")])]
)
