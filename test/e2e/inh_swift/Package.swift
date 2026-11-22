// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "InhApp",
    dependencies: [.package(path: "../inh_core/bindings/swift/InhCore")],
    targets: [.executableTarget(name: "InhApp", dependencies: [.product(name: "InhCore", package: "InhCore")])]
)
