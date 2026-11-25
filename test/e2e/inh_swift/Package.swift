// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "InhApp",
    // iOS bindings require iOS 13.0+ (spinbind Platform::Ios::MIN_VERSION)
    platforms: [.iOS("13.0")],
    dependencies: [.package(path: "../inh_core/bindings/swift/InhCore")],
    targets: [.executableTarget(name: "InhApp", dependencies: [.product(name: "InhCore", package: "InhCore")])]
)
