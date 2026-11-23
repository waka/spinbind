// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ThrApp",
    // iOS 向けのバインディングは iOS 13.0 以上（spinbind の Platform::Ios::MIN_VERSION）
    platforms: [.iOS("13.0")],
    dependencies: [.package(path: "../thr_core/bindings/swift/ThrCore")],
    targets: [.executableTarget(name: "ThrApp", dependencies: [.product(name: "ThrCore", package: "ThrCore")])]
)
